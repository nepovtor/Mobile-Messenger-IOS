import assert from "node:assert/strict";
import test from "node:test";
import { WebSocket } from "ws";
import { MessageEvent } from "@nestjs/common";
import { RealtimeService } from "../src/modules/realtime/realtime.service";

type FakeSocket = {
  readyState: number;
  pingCount: number;
  bufferedAmount: number;
  sent: string[];
  sendFailure: "throw" | "callback" | null;
  pingFailure: boolean;
  terminated: boolean;
  listeners: Record<string, Array<() => void>>;
  on: (event: string, listener: () => void) => void;
  off: (event: string, listener: () => void) => void;
  ping: (
    data?: unknown,
    mask?: boolean,
    callback?: (error?: Error) => void,
  ) => void;
  send: (payload: string, callback?: (error?: Error) => void) => void;
  terminate: () => void;
};

type ConnectionMetaProbe = {
  userID: string;
  lastPongAt: number;
};

type RealtimeServiceProbe = {
  connectionMeta: Map<WebSocket, ConnectionMetaProbe | object>;
  flushHeartbeat: () => void;
  userStreams: Map<string, unknown>;
  userConnections: Map<string, Set<WebSocket>>;
  ipConnections: Map<string, Set<WebSocket>>;
};

function createFakeSocket(): FakeSocket {
  return {
    readyState: WebSocket.OPEN,
    pingCount: 0,
    bufferedAmount: 0,
    sent: [],
    sendFailure: null,
    pingFailure: false,
    terminated: false,
    listeners: {},
    on(event, listener) {
      this.listeners[event] = this.listeners[event] ?? [];
      this.listeners[event].push(listener);
    },
    off(event, listener) {
      this.listeners[event] = (this.listeners[event] ?? []).filter(
        (item) => item !== listener,
      );
    },
    ping() {
      if (this.pingFailure) {
        throw new Error("Ping failed");
      }
      this.pingCount += 1;
    },
    send(payload, callback) {
      if (this.sendFailure === "throw") {
        throw new Error("Send failed");
      }
      if (this.sendFailure === "callback") {
        queueMicrotask(() => callback?.(new Error("Send failed")));
        return;
      }
      this.sent.push(payload);
      callback?.();
    },
    terminate() {
      this.terminated = true;
      this.readyState = WebSocket.CLOSED;
    },
  };
}

test("heartbeat closes dead connections", () => {
  process.env["REALTIME_HEARTBEAT_INTERVAL_MS"] = "10";
  process.env["REALTIME_HEARTBEAT_TIMEOUT_MS"] = "20";

  const service = new RealtimeService();
  const socket = createFakeSocket() as WebSocket & FakeSocket;
  service.registerConnection("user-1", "device-1", socket);

  const serviceProbe = service as object as RealtimeServiceProbe;
  const meta = serviceProbe.connectionMeta.get(socket) as
    | ConnectionMetaProbe
    | undefined;
  assert.ok(meta);
  meta.lastPongAt = Date.now() - 100;

  serviceProbe.flushHeartbeat();

  assert.equal(serviceProbe.connectionMeta.size, 0);
  assert.equal(socket.terminated, true);
});

test("heartbeat pings healthy connections", () => {
  process.env["REALTIME_HEARTBEAT_INTERVAL_MS"] = "10";
  process.env["REALTIME_HEARTBEAT_TIMEOUT_MS"] = "200";

  const service = new RealtimeService();
  const socket = createFakeSocket() as WebSocket & FakeSocket;
  service.registerConnection("user-1", "device-1", socket);

  const serviceProbe = service as object as RealtimeServiceProbe;
  serviceProbe.flushHeartbeat();

  assert.equal(socket.pingCount, 1);
  assert.equal(socket.terminated, false);
});

test("realtime enforces a per-IP connection ceiling", () => {
  const service = new RealtimeService();
  for (let index = 0; index < 24; index += 1) {
    const socket = createFakeSocket() as WebSocket & FakeSocket;
    assert.equal(
      service.registerConnection(
        `user-${index}`,
        `device-${index}`,
        socket,
        "ip-key",
      ),
      true,
    );
  }

  const rejectedSocket = createFakeSocket() as WebSocket & FakeSocket;
  assert.equal(
    service.registerConnection(
      "user-rejected",
      "device-rejected",
      rejectedSocket,
      "ip-key",
    ),
    false,
  );
});

test("realtime rate limits each event type per connection", () => {
  const service = new RealtimeService();
  const socket = createFakeSocket() as WebSocket & FakeSocket;
  assert.equal(
    service.registerConnection("user-1", "device-1", socket, "ip-key"),
    true,
  );

  for (let index = 0; index < 60; index += 1) {
    assert.equal(service.consumeEventQuota(socket, "typing.started"), true);
  }
  assert.equal(service.consumeEventQuota(socket, "typing.started"), false);
  assert.equal(service.consumeEventQuota(socket, "message.read"), true);
});

test("offline events and unsubscribed observables do not retain SSE streams", () => {
  const service = new RealtimeService();
  const probe = service as object as RealtimeServiceProbe;
  const event = { event: "message.created", data: { messageID: "message-1" } };
  for (let index = 0; index < 100; index += 1) {
    service.sendToUser(`offline-${index}`, event);
  }
  const observable = service.subscribe("user-1");
  assert.equal(probe.userStreams.size, 0);
  const firstEvents: MessageEvent[] = [];
  const secondEvents: MessageEvent[] = [];
  const first = observable.subscribe((value) => firstEvents.push(value));
  const second = observable.subscribe((value) => secondEvents.push(value));
  try {
    assert.equal(probe.userStreams.size, 1);
    service.sendToUser("user-1", event);
    assert.deepEqual(firstEvents, [{ type: event.event, data: event.data }]);
    assert.deepEqual(secondEvents, firstEvents);
    first.unsubscribe();
    assert.equal(probe.userStreams.size, 1);
    service.sendToUser("user-1", event);
    assert.equal(firstEvents.length, 1);
    assert.equal(secondEvents.length, 2);
    second.unsubscribe();
    assert.equal(probe.userStreams.size, 0);
    service.sendToUser("user-1", event);
    assert.equal(probe.userStreams.size, 0);
  } finally {
    first.unsubscribe();
    second.unsubscribe();
  }

  const reconnected = service.subscribe("user-1").subscribe();
  assert.equal(probe.userStreams.size, 1);
  service.onModuleDestroy();
  assert.equal(reconnected.closed, true);
  assert.equal(probe.userStreams.size, 0);
});

test("a slow or failed socket cannot prevent healthy sockets or SSE receiving events", async () => {
  const service = new RealtimeService();
  const socket = () => createFakeSocket() as WebSocket & FakeSocket;
  const slow = socket();
  const thrown = socket();
  const asyncFailure = socket();
  const healthy = socket();
  const otherUser = socket();
  slow.bufferedAmount = 4 * 1024 * 1024;
  thrown.sendFailure = "throw";
  asyncFailure.sendFailure = "callback";
  for (const connection of [slow, thrown, asyncFailure, healthy]) {
    assert.equal(
      service.registerConnection("user-1", "device-1", connection, "ip-key"),
      true,
    );
  }
  service.registerConnection("user-2", "device-2", otherUser, "ip-key");
  const sseEvents: MessageEvent[] = [];
  const subscriber = service
    .subscribe("user-1")
    .subscribe((event) => sseEvents.push(event));
  try {
    const event = {
      event: "message.created",
      data: { messageID: "message-1" },
    };
    service.broadcastToUsers(["user-1", "user-2"], event);
    assert.equal(slow.terminated, true);
    assert.equal(thrown.terminated, true);
    await new Promise<void>((resolve) => queueMicrotask(resolve));
    assert.equal(asyncFailure.terminated, true);
    assert.deepEqual(healthy.sent, [JSON.stringify(event)]);
    assert.deepEqual(otherUser.sent, [JSON.stringify(event)]);
    assert.deepEqual(sseEvents, [{ type: event.event, data: event.data }]);
    const probe = service as object as RealtimeServiceProbe;
    assert.equal(probe.connectionMeta.size, 2);
    assert.equal(probe.ipConnections.get("ip-key")?.size, 2);
    assert.equal(probe.userConnections.get("user-1")?.size, 1);
    assert.equal(service.consumeEventQuota(slow, "typing.started"), false);
    assert.equal(service.consumeEventQuota(healthy, "typing.started"), true);
  } finally {
    subscriber.unsubscribe();
    service.onModuleDestroy();
  }
});

test("device-targeted delivery remains isolated even when one connection fails", () => {
  const service = new RealtimeService();
  const failing = createFakeSocket() as WebSocket & FakeSocket;
  const healthy = createFakeSocket() as WebSocket & FakeSocket;
  const otherDevice = createFakeSocket() as WebSocket & FakeSocket;
  failing.sendFailure = "throw";
  service.registerConnection("user-1", "device-1", failing);
  service.registerConnection("user-1", "device-1", healthy);
  service.registerConnection("user-1", "device-2", otherDevice);
  const event = {
    event: "encrypted-message.created",
    data: { envelopeID: "opaque" },
  };
  assert.throws(
    () => service.sendToDevice("user-1", "device-1", event),
    /Realtime device delivery failed/,
  );
  assert.deepEqual(healthy.sent, [JSON.stringify(event)]);
  assert.deepEqual(otherDevice.sent, []);
  assert.equal(failing.terminated, true);
  service.onModuleDestroy();
});

test("closed and duplicate socket registrations are rejected without losing quotas", () => {
  const service = new RealtimeService();
  const socket = createFakeSocket() as WebSocket & FakeSocket;
  assert.equal(
    service.registerConnection("user-1", "device-1", socket, "ip-1"),
    true,
  );
  assert.equal(
    service.registerConnection("user-2", "device-2", socket, "ip-2"),
    false,
  );
  service.unregisterConnection("user-2", socket);
  const probe = service as object as RealtimeServiceProbe;
  assert.equal(probe.connectionMeta.size, 1);
  assert.equal(probe.ipConnections.get("ip-1")?.size, 1);
  assert.equal(service.consumeEventQuota(socket, "typing.started"), true);
  service.onModuleDestroy();
  assert.equal(probe.connectionMeta.size, 0);
  assert.equal(probe.ipConnections.size, 0);
  assert.equal(probe.userConnections.size, 0);
  assert.equal(socket.terminated, true);
  assert.equal(service.registerConnection("user-1", "device-1", socket), false);
});

test("a heartbeat failure does not interrupt healthy connections", () => {
  const service = new RealtimeService();
  const bad = createFakeSocket() as WebSocket & FakeSocket;
  const good = createFakeSocket() as WebSocket & FakeSocket;
  bad.pingFailure = true;
  service.registerConnection("user-1", "device-1", bad);
  service.registerConnection("user-2", "device-2", good);
  const probe = service as object as RealtimeServiceProbe;
  probe.flushHeartbeat();
  assert.equal(bad.terminated, true);
  assert.equal(good.pingCount, 1);
  assert.equal(probe.connectionMeta.size, 1);
  service.onModuleDestroy();
});
