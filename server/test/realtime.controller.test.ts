import "reflect-metadata";
import assert from "node:assert/strict";
import test from "node:test";
import { MessageEvent } from "@nestjs/common";
import { DataSource } from "typeorm";
import { AuthMethod } from "../src/entities/user.entity";
import { AuthenticatedUser } from "../src/modules/common/authenticated-user";
import { RealtimeController } from "../src/modules/realtime/realtime.controller";
import { RealtimeService } from "../src/modules/realtime/realtime.service";

const user: AuthenticatedUser = {
  sub: "user-a",
  sid: "session-a",
  jti: "access-a",
  role: "user",
  sessionVersion: 2,
  deviceUuid: "device-a",
  login: "fixture",
  displayName: "Fixture",
  contact: "fixture",
  method: AuthMethod.PHONE,
  phone: "fixture",
};

const event = (messageID: string) => ({
  event: "message.created",
  data: { messageID },
});
const flush = () => new Promise<void>((resolve) => setImmediate(resolve));

function fixture(
  check: (parameters: unknown[]) => Promise<{ allowed: number }[]>,
) {
  const realtime = new RealtimeService();
  const database = {
    query: async (_sql: string, parameters: unknown[]) => check(parameters),
  } as unknown as DataSource;
  const controller = new RealtimeController(realtime, database);
  return { controller, realtime };
}

test("each SSE session is independently revalidated before delivery", async () => {
  const otherSession = { ...user, sid: "session-b", deviceUuid: "device-b" };
  let revoked = false;
  const calls: unknown[][] = [];
  const { controller, realtime } = fixture(async (parameters) => {
    calls.push(parameters);
    return revoked && parameters[0] === user.sid ? [] : [{ allowed: 1 }];
  });
  const received: MessageEvent[] = [];
  const healthy: MessageEvent[] = [];
  const first = controller
    .events(user)
    .subscribe((value) => received.push(value));
  const other = controller
    .events(otherSession)
    .subscribe((value) => healthy.push(value));
  try {
    await flush();
    realtime.sendToUser(user.sub, event("before"));
    await flush();
    assert.equal(received.length, 1);
    assert.equal(healthy.length, 1);
    revoked = true;
    realtime.sendToUser(user.sub, event("after"));
    await flush();
    assert.equal(first.closed, true);
    assert.equal(received.length, 1);
    assert.equal(other.closed, false);
    assert.deepEqual(healthy[1]?.data, { messageID: "after" });
    assert.deepEqual(calls[0], [
      user.sid,
      user.sub,
      user.deviceUuid,
      user.sessionVersion,
    ]);
  } finally {
    first.unsubscribe();
    other.unsubscribe();
    realtime.onModuleDestroy();
  }
});

test("queued SSE events cannot reuse an older authorization and are ordered", async () => {
  let release!: (rows: { allowed: number }[]) => void;
  let checks = 0;
  let revoked = false;
  const { controller, realtime } = fixture(async () => {
    checks += 1;
    if (checks === 2)
      return new Promise<{ allowed: number }[]>((resolve) => {
        release = resolve;
      });
    return revoked ? [] : [{ allowed: 1 }];
  });
  const received: MessageEvent[] = [];
  const stream = controller
    .events(user)
    .subscribe((value) => received.push(value));
  try {
    await flush();
    realtime.sendToUser(user.sub, event("first"));
    realtime.sendToUser(user.sub, event("second"));
    assert.equal(received.length, 0);
    assert.equal(checks, 2); // only one in-flight read
    revoked = true;
    release([{ allowed: 1 }]); // result of the earlier snapshot
    await flush();
    assert.deepEqual(
      received.map((item) => item.data),
      [{ messageID: "first" }],
    );
    assert.equal(stream.closed, true);
    assert.equal(checks, 3);
  } finally {
    release?.([]);
    stream.unsubscribe();
    realtime.onModuleDestroy();
  }
});

test("SSE closes on a DB error without exposing the error or event", async () => {
  let calls = 0;
  const { controller, realtime } = fixture(async () => {
    if (++calls > 1) throw new Error("DB unavailable");
    return [{ allowed: 1 }];
  });
  const received: MessageEvent[] = [];
  const stream = controller
    .events(user)
    .subscribe((value) => received.push(value));
  try {
    await flush();
    realtime.sendToUser(user.sub, event("private"));
    await flush();
    assert.equal(stream.closed, true);
    assert.equal(received.length, 0);
  } finally {
    stream.unsubscribe();
    realtime.onModuleDestroy();
  }
});

test("SSE bounds authorization backlog and releases the user's slot", async () => {
  let release!: (rows: { allowed: number }[]) => void;
  let stalled = true;
  const { controller, realtime } = fixture(async () => {
    if (stalled)
      return new Promise<{ allowed: number }[]>((resolve) => {
        release = resolve;
      });
    return [{ allowed: 1 }];
  });
  const received: MessageEvent[] = [];
  const stream = controller
    .events(user)
    .subscribe((value) => received.push(value));
  try {
    for (let index = 0; index < 40; index += 1)
      realtime.sendToUser(user.sub, event(String(index)));
    assert.equal(stream.closed, true);
    stalled = false;
    release([{ allowed: 1 }]);
    await flush();
    assert.equal(received.length, 0);
    const replacement = controller.events(user).subscribe();
    assert.equal(replacement.closed, false);
    replacement.unsubscribe();
  } finally {
    release?.([]);
    stream.unsubscribe();
    realtime.onModuleDestroy();
  }
});

test("an idle SSE stream revalidates and closes after revocation", async () => {
  const old = process.env["REALTIME_SESSION_REVALIDATION_INTERVAL_MS"];
  process.env["REALTIME_SESSION_REVALIDATION_INTERVAL_MS"] = "50";
  let active = true;
  const { controller, realtime } = fixture(async () =>
    active ? [{ allowed: 1 }] : [],
  );
  let resolveClosed!: () => void;
  const closed = new Promise<void>((resolve) => {
    resolveClosed = resolve;
  });
  const stream = controller.events(user).subscribe({ complete: resolveClosed });
  let timeout: ReturnType<typeof setTimeout> | undefined;
  try {
    await flush();
    active = false;
    await Promise.race([
      closed,
      new Promise<never>((_resolve, reject) => {
        timeout = setTimeout(
          () => reject(new Error("SSE did not close")),
          3000,
        );
      }),
    ]);
    assert.equal(stream.closed, true);
  } finally {
    clearTimeout(timeout);
    if (old === undefined)
      delete process.env["REALTIME_SESSION_REVALIDATION_INTERVAL_MS"];
    else process.env["REALTIME_SESSION_REVALIDATION_INTERVAL_MS"] = old;
    stream.unsubscribe();
    realtime.onModuleDestroy();
  }
});

test("SSE enforces and releases the per-user subscription ceiling", async () => {
  const { controller, realtime } = fixture(async () => [{ allowed: 1 }]);
  const streams = Array.from({ length: 8 }, () =>
    controller.events(user).subscribe(),
  );
  try {
    assert.equal(controller.events(user).subscribe().closed, true);
    streams[0]!.unsubscribe();
    const replacement = controller.events(user).subscribe();
    assert.equal(replacement.closed, false);
    streams.push(replacement);
    await flush();
  } finally {
    streams.forEach((stream) => stream.unsubscribe());
    realtime.onModuleDestroy();
  }
});
