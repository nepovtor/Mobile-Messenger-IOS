import { Controller, MessageEvent, Sse, UseGuards } from "@nestjs/common";
import { Observable, Subscription } from "rxjs";
import { DataSource } from "typeorm";
import { CurrentUser } from "../auth/decorators/current-user.decorator";
import { AuthGuard } from "../auth/auth.guard";
import { AuthenticatedUser } from "../common/authenticated-user";
import { getRealtimeSessionRevalidationIntervalMs } from "../common/runtime-config";
import { RealtimeService } from "./realtime.service";

const MAX_STREAMS_PER_USER = 8;
const MAX_PENDING_EVENTS = 32;
const MAX_PENDING_BYTES = 4 * 1024 * 1024;
const AUTHORIZATION_TIMEOUT_MS = 10_000;

@Controller("realtime")
export class RealtimeController {
  private readonly streamCounts = new Map<string, number>();

  constructor(
    private readonly realtimeService: RealtimeService,
    private readonly database: DataSource,
  ) {}

  @Sse("events")
  @UseGuards(AuthGuard)
  events(@CurrentUser() user: AuthenticatedUser): Observable<MessageEvent> {
    // HTTP authentication only runs when the connection opens. Bind every
    // delivery to the original session/device, not merely the user ID.
    return new Observable<MessageEvent>((subscriber) => {
      const count = this.streamCounts.get(user.sub) ?? 0;
      if (count >= MAX_STREAMS_PER_USER) {
        subscriber.complete();
        return;
      }
      this.streamCounts.set(user.sub, count + 1);

      const source = new Subscription();
      const pending: { event: MessageEvent; bytes: number }[] = [];
      let pendingBytes = 0;
      let draining = false;
      let idleCheckPending = false;
      let periodicCheck: ReturnType<typeof setInterval> | undefined;
      let deadline: ReturnType<typeof setTimeout> | undefined;

      subscriber.add(() => {
        source.unsubscribe();
        clearInterval(periodicCheck);
        clearTimeout(deadline);
        pending.length = 0;
        pendingBytes = 0;
        const remaining = (this.streamCounts.get(user.sub) ?? 1) - 1;
        if (remaining === 0) this.streamCounts.delete(user.sub);
        else this.streamCounts.set(user.sub, remaining);
      });

      const drain = async (): Promise<void> => {
        if (draining || subscriber.closed) return;
        draining = true;
        try {
          do {
            const next = pending.shift();
            if (next) pendingBytes -= next.bytes;
            idleCheckPending = false;

            // No queued event may be emitted until its own fresh authorization
            // has succeeded. A stalled/unavailable DB closes the stream.
            deadline = setTimeout(
              () => subscriber.complete(),
              AUTHORIZATION_TIMEOUT_MS,
            );
            const allowed = await this.sessionIsCurrent(user);
            clearTimeout(deadline);
            if (subscriber.closed) return;
            if (!allowed) {
              subscriber.complete();
              return;
            }
            if (next) subscriber.next(next.event);
          } while (pending.length > 0 || idleCheckPending);
        } catch {
          subscriber.complete();
        } finally {
          draining = false;
        }
      };

      const revalidate = () => {
        if (subscriber.closed) return;
        idleCheckPending = true;
        void drain();
      };
      source.add(
        this.realtimeService.subscribe(user.sub).subscribe({
          next: (event) => {
            if (subscriber.closed) return;
            let bytes: number;
            try {
              bytes = Buffer.byteLength(JSON.stringify(event));
            } catch {
              subscriber.complete();
              return;
            }
            // Bound memory if events arrive faster than the DB can validate.
            // Closing causes reconnect; clients recover via the durable API.
            if (
              pending.length >= MAX_PENDING_EVENTS ||
              pendingBytes + bytes > MAX_PENDING_BYTES
            ) {
              subscriber.complete();
              return;
            }
            pending.push({ event, bytes });
            pendingBytes += bytes;
            void drain();
          },
          error: () => subscriber.complete(),
          complete: () => subscriber.complete(),
        }),
      );
      if (!subscriber.closed) {
        periodicCheck = setInterval(
          revalidate,
          getRealtimeSessionRevalidationIntervalMs(),
        );
        revalidate();
      }
    });
  }

  private async sessionIsCurrent(user: AuthenticatedUser): Promise<boolean> {
    // One MVCC snapshot for the session and account; a revoked session cannot
    // pass by combining a prior session read with a newer account read.
    const rows: { allowed: number }[] = await this.database.query(
      `SELECT 1 AS allowed FROM auth_sessions s
      JOIN users u ON u.id=s.principal_id
      WHERE s.id=$1 AND s.principal_id=$2 AND s.device_uuid=$3
        AND s.principal_type='user' AND s.revoked_at IS NULL
        AND s.expires_at>CURRENT_TIMESTAMP
        AND u.status='active' AND u.session_version=$4`,
      [user.sid, user.sub, user.deviceUuid, user.sessionVersion],
    );
    return rows.length === 1;
  }
}
