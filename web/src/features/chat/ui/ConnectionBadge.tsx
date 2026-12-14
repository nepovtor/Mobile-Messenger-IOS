import type { ConnectionState } from "@/features/chat/realtime/realtimeTypes";
import { Badge } from "@/components/ui/Badge";

const connectionMeta = {
  connected: {
    label: "В сети",
    tone: "success",
  },
  connecting: {
    label: "Подключение",
    tone: "neutral",
  },
  reconnecting: {
    label: "Переподключение",
    tone: "warning",
  },
  disconnected: {
    label: "Нет связи",
    tone: "warning",
  },
  failed: {
    label: "Ошибка соединения",
    tone: "danger",
  },
} as const;

function getConnectionBadgeMeta(state: ConnectionState) {
  return connectionMeta[state];
}

export function ConnectionBadge({ state }: { state: ConnectionState }) {
  const meta = getConnectionBadgeMeta(state);

  return (
    <Badge tone={meta.tone} pulseDot>
      {meta.label}
    </Badge>
  );
}
