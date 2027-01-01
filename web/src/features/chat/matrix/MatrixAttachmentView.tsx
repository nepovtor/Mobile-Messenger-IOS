import { useEffect, useRef, useState } from "react";
import { AudioLines, Image, LockKeyhole, X } from "lucide-react";
import type { SecureMessage, MatrixRoomTransport } from "./matrixRoomTransport";

export function MatrixAttachmentView({
  message,
  chatID,
  transport,
}: {
  message: SecureMessage;
  chatID: string;
  transport: MatrixRoomTransport;
}) {
  const [url, setURL] = useState<string>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();
  const generation = useRef(0);
  const resource = useRef<string | undefined>(undefined);
  useEffect(() => {
    const scope = generation;
    const object = resource;
    const current = ++scope.current;
    return () => {
      if (scope.current === current) scope.current++;
      if (object.current) URL.revokeObjectURL(object.current);
      object.current = undefined;
    };
  }, []);
  async function open() {
    if (busy || url) return;
    const current = generation.current;
    setBusy(true);
    setError(undefined);
    try {
      const blob = await transport.download(chatID, message.id);
      if (generation.current !== current) return;
      resource.current = URL.createObjectURL(blob);
      setURL(resource.current);
    } catch {
      if (generation.current === current)
        setError("Не удалось проверить и открыть вложение");
    } finally {
      if (generation.current === current) setBusy(false);
    }
  }
  const attachment = message.attachment;
  if (!attachment) return null;
  return (
    <div className="mx-raised mt-3 space-y-3 rounded-xl border mx-divider p-3">
      <div className="flex items-center gap-2">
        {attachment.kind === "image" ? (
          <Image size={18} aria-hidden="true" className="mx-muted shrink-0" />
        ) : (
          <AudioLines
            size={18}
            aria-hidden="true"
            className="mx-muted shrink-0"
          />
        )}
        <div className="min-w-0 flex-1">
          <p className="break-all text-sm font-medium">{attachment.name}</p>
          <p className="mx-muted flex items-center gap-1 text-xs">
            <LockKeyhole size={12} aria-hidden="true" />
            {url ? "Вложение проверено и открыто" : "Защищённое вложение"}
          </p>
        </div>
        {url && (
          <button
            className="mx-icon-action"
            aria-label="Закрыть вложение"
            onClick={() => {
              if (resource.current) URL.revokeObjectURL(resource.current);
              resource.current = undefined;
              setURL(undefined);
            }}
          >
            <X size={18} aria-hidden="true" />
          </button>
        )}
      </div>
      {!url && (
        <button
          className="mx-control w-full"
          disabled={busy}
          onClick={() => void open()}
        >
          {busy ? "Проверяем вложение…" : "Проверить и открыть"}
        </button>
      )}
      {url && attachment.kind === "image" && (
        <img
          src={url}
          alt={attachment.name}
          className="max-h-96 max-w-full rounded-xl"
        />
      )}
      {url && attachment.kind === "audio" && (
        <audio
          controls
          src={url}
          preload="metadata"
          aria-label={attachment.name}
          className="max-w-full"
        />
      )}
      {error && (
        <p role="alert" className="mx-danger text-xs">
          {error}
        </p>
      )}
    </div>
  );
}
