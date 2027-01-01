import { LoaderCircle, Mic, SendHorizonal, Square, X } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { toastStore } from "@/shared/model/toastStore";

const MAX_RECORDING_SECONDS = 120;
const VOICE_MIME_TYPE_CANDIDATES = [
  "audio/mp4;codecs=mp4a.40.2",
  "audio/mp4",
  "audio/webm;codecs=opus",
  "audio/webm",
] as const;

function selectVoiceRecorderMimeType() {
  if (typeof MediaRecorder === "undefined") {
    return null;
  }
  return (
    VOICE_MIME_TYPE_CANDIDATES.find((mimeType) =>
      MediaRecorder.isTypeSupported(mimeType),
    ) ?? null
  );
}

function formatRecordingDuration(seconds: number) {
  const minutes = Math.floor(seconds / 60);
  return `${minutes}:${String(seconds % 60).padStart(2, "0")}`;
}

function voiceErrorMessage(error: unknown) {
  if (error instanceof DOMException) {
    if (error.name === "NotAllowedError") {
      return "Разрешите доступ к микрофону в настройках браузера.";
    }
    if (error.name === "NotFoundError") {
      return "Микрофон не найден.";
    }
  }
  return error instanceof Error
    ? error.message
    : "Не удалось записать голосовое сообщение.";
}

export function MessageInput({
  onSend,
  onSendVoice,
  onTypingStart,
  onTypingStop,
}: {
  onSend: (text: string) => Promise<void>;
  onSendVoice: (recording: Blob) => Promise<void>;
  onTypingStart: () => void;
  onTypingStop: () => void;
}) {
  const [value, setValue] = useState("");
  const [isSending, setSending] = useState(false);
  const [isRecording, setRecording] = useState(false);
  const [isStartingRecording, setStartingRecording] = useState(false);
  const [isUploadingVoice, setUploadingVoice] = useState(false);
  const [recordingSeconds, setRecordingSeconds] = useState(0);
  const typingTimeoutRef = useRef<number | null>(null);
  const recordingTimerRef = useRef<number | null>(null);
  const textareaRef = useRef<HTMLTextAreaElement | null>(null);
  const recorderRef = useRef<MediaRecorder | null>(null);
  const recordingStreamRef = useRef<MediaStream | null>(null);
  const recordingChunksRef = useRef<BlobPart[]>([]);
  const recordingCancelledRef = useRef(false);
  const mountedRef = useRef(true);
  const startingRecordingRef = useRef(false);
  const sendingRef = useRef(false);
  const typingActiveRef = useRef(false);
  const typingStopRef = useRef(onTypingStop);
  useEffect(() => {
    typingStopRef.current = onTypingStop;
  }, [onTypingStop]);

  useEffect(() => {
    const element = textareaRef.current;
    if (!element) {
      return;
    }

    element.style.height = "0px";
    element.style.height = `${Math.min(element.scrollHeight, 132)}px`;
  }, [value]);

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      recordingCancelledRef.current = true;
      if (typingTimeoutRef.current !== null) {
        window.clearTimeout(typingTimeoutRef.current);
        typingTimeoutRef.current = null;
      }
      if (typingActiveRef.current) {
        typingActiveRef.current = false;
        typingStopRef.current();
      }
      if (recordingTimerRef.current !== null) {
        window.clearInterval(recordingTimerRef.current);
        recordingTimerRef.current = null;
      }

      const recorder = recorderRef.current;
      if (recorder) {
        recorder.onstop = null;
        recorder.ondataavailable = null;
        recorder.onerror = null;
        if (recorder.state !== "inactive") recorder.stop();
      }
      recordingChunksRef.current = [];
      recordingStreamRef.current?.getTracks().forEach((track) => track.stop());
    };
  }, []);

  const clearTyping = () => {
    if (typingTimeoutRef.current !== null) {
      window.clearTimeout(typingTimeoutRef.current);
      typingTimeoutRef.current = null;
    }
    if (typingActiveRef.current) {
      typingActiveRef.current = false;
      onTypingStop();
    }
  };

  const queueTypingStop = () => {
    if (typingTimeoutRef.current !== null) {
      window.clearTimeout(typingTimeoutRef.current);
    }
    typingTimeoutRef.current = window.setTimeout(clearTyping, 1200);
  };

  const submit = async () => {
    const text = value.trim();
    if (
      !text ||
      sendingRef.current ||
      startingRecordingRef.current ||
      isRecording ||
      isUploadingVoice
    )
      return;

    sendingRef.current = true;
    setSending(true);
    setValue("");
    clearTyping();

    try {
      await onSend(text);
    } catch {
      if (mountedRef.current) {
        setValue((current) => current || text);
        toastStore.getState().showToast({
          tone: "danger",
          title: "Сообщение",
          message: "Не удалось отправить сообщение. Попробуйте ещё раз.",
        });
      }
    } finally {
      sendingRef.current = false;
      if (mountedRef.current) setSending(false);
    }
  };

  const finishRecorder = (cancelled: boolean) => {
    const recorder = recorderRef.current;
    if (!recorder || recorder.state === "inactive") {
      return;
    }
    recordingCancelledRef.current = cancelled;
    recorder.stop();
  };

  const startRecording = async () => {
    if (
      sendingRef.current ||
      startingRecordingRef.current ||
      isRecording ||
      isUploadingVoice
    ) {
      return;
    }
    startingRecordingRef.current = true;
    setStartingRecording(true);

    try {
      const mimeType = selectVoiceRecorderMimeType();
      if (!mimeType || !navigator.mediaDevices?.getUserMedia) {
        throw new Error(
          "Запись голоса не поддерживается здесь. Откройте приложение в Safari или Chrome.",
        );
      }

      clearTyping();
      const stream = await navigator.mediaDevices.getUserMedia({
        audio: {
          autoGainControl: true,
          echoCancellation: true,
          noiseSuppression: true,
        },
      });
      // Permission prompts can outlive the room. Release a late stream
      // immediately; never record or send it from an unmounted composer.
      if (!mountedRef.current) {
        stream.getTracks().forEach((track) => track.stop());
        return;
      }
      recordingStreamRef.current = stream;
      const recorder = new MediaRecorder(stream, {
        mimeType,
        audioBitsPerSecond: 64_000,
      });

      recorderRef.current = recorder;
      recordingChunksRef.current = [];
      recordingCancelledRef.current = false;
      setRecordingSeconds(0);

      recorder.ondataavailable = (event) => {
        if (event.data.size > 0) {
          recordingChunksRef.current.push(event.data);
        }
      };
      recorder.onerror = () => {
        recordingCancelledRef.current = true;
        finishRecorder(true);
        if (!mountedRef.current) return;
        toastStore.getState().showToast({
          tone: "danger",
          title: "Голосовое сообщение",
          message: "Запись была прервана. Попробуйте ещё раз.",
        });
      };
      recorder.onstop = () => {
        if (recordingTimerRef.current) {
          window.clearInterval(recordingTimerRef.current);
          recordingTimerRef.current = null;
        }
        stream.getTracks().forEach((track) => track.stop());
        recordingStreamRef.current = null;
        recorderRef.current = null;
        if (!mountedRef.current) return;
        setRecording(false);

        if (recordingCancelledRef.current) {
          recordingChunksRef.current = [];
          setRecordingSeconds(0);
          return;
        }

        const normalizedMimeType = mimeType.startsWith("audio/mp4")
          ? "audio/mp4"
          : "audio/webm";
        const recording = new Blob(recordingChunksRef.current, {
          type: normalizedMimeType,
        });
        recordingChunksRef.current = [];
        setUploadingVoice(true);
        void onSendVoice(recording)
          .catch((error: unknown) => {
            if (!mountedRef.current) return;
            toastStore.getState().showToast({
              tone: "danger",
              title: "Голосовое сообщение",
              message: voiceErrorMessage(error),
            });
          })
          .finally(() => {
            if (!mountedRef.current) return;
            setUploadingVoice(false);
            setRecordingSeconds(0);
          });
      };

      recorder.start(250);
      setRecording(true);
      const startedAt = Date.now();
      recordingTimerRef.current = window.setInterval(() => {
        const seconds = Math.min(
          Math.floor((Date.now() - startedAt) / 1000),
          MAX_RECORDING_SECONDS,
        );
        setRecordingSeconds(seconds);
        if (
          seconds >= MAX_RECORDING_SECONDS &&
          recorder.state === "recording"
        ) {
          recorder.stop();
        }
      }, 1000);
    } catch (error) {
      recordingStreamRef.current?.getTracks().forEach((track) => track.stop());
      recordingStreamRef.current = null;
      recorderRef.current = null;
      if (!mountedRef.current) return;
      setRecording(false);
      toastStore.getState().showToast({
        tone: "danger",
        title: "Голосовое сообщение",
        message: voiceErrorMessage(error),
      });
    } finally {
      startingRecordingRef.current = false;
      if (mountedRef.current) setStartingRecording(false);
    }
  };

  return (
    <form
      className="messenger-input border-t border-[var(--bf-border)] bg-[var(--bf-sidebar)] px-3 pt-3 sm:px-5"
      onSubmit={(event) => {
        event.preventDefault();
        void submit();
      }}
    >
      <div className="bf-composer-content flex min-h-[60px] items-end gap-2 rounded-2xl border border-[var(--bf-control-border)] bg-[var(--bf-control)] px-2 py-2 focus-within:border-[var(--bf-focus)]">
        {isRecording ? (
          <div className="flex min-h-11 flex-1 items-center gap-3 px-2">
            <span className="h-2.5 w-2.5 animate-pulse rounded-full bg-[var(--bf-danger)]" />
            <span className="font-mono text-sm text-[var(--bf-danger)]">
              {formatRecordingDuration(recordingSeconds)}
            </span>
            <span className="text-xs text-[var(--bf-muted)]">Идёт запись</span>
          </div>
        ) : (
          <textarea
            ref={textareaRef}
            rows={1}
            aria-label="Сообщение"
            value={value}
            placeholder="Сообщение…"
            maxLength={4000}
            disabled={isUploadingVoice || isStartingRecording}
            onBlur={clearTyping}
            onChange={(event) => {
              const nextValue = event.target.value;
              setValue(nextValue);

              if (nextValue.trim()) {
                if (!typingActiveRef.current) {
                  typingActiveRef.current = true;
                  onTypingStart();
                }
                queueTypingStop();
              } else {
                clearTyping();
              }
            }}
            onKeyDown={(event) => {
              if (
                event.key === "Enter" &&
                !event.shiftKey &&
                !event.nativeEvent.isComposing &&
                event.keyCode !== 229
              ) {
                event.preventDefault();
                void submit();
              }
            }}
            className="max-h-32 min-h-[44px] min-w-0 flex-1 resize-none bg-transparent px-3 py-2 text-[16px] leading-6 text-[var(--bf-text)] outline-none placeholder:text-[var(--bf-muted)] disabled:opacity-60 sm:text-sm"
          />
        )}

        {isRecording ? (
          <>
            <button
              type="button"
              aria-label="Отменить запись"
              className="flex h-11 w-11 shrink-0 items-center justify-center rounded-full text-[var(--bf-text)] transition hover:bg-[var(--bf-hover)] hover:text-[var(--bf-text)] active:scale-95"
              onClick={() => finishRecorder(true)}
            >
              <X className="h-5 w-5" />
            </button>
            <button
              type="button"
              aria-label="Отправить голосовое сообщение"
              className="flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-[var(--bf-danger)] text-[var(--bf-danger-ink)] transition-colors hover:brightness-110 active:scale-95"
              onClick={() => finishRecorder(false)}
            >
              <Square className="h-4 w-4 fill-current" />
            </button>
          </>
        ) : (
          <>
            {!value.trim() ? (
              <button
                type="button"
                aria-label="Записать голосовое сообщение"
                disabled={isSending || isUploadingVoice || isStartingRecording}
                className="flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-[var(--bf-hover)] text-[var(--bf-info)] transition hover:bg-[var(--bf-raised)] active:scale-95 disabled:cursor-not-allowed disabled:opacity-60"
                onClick={() => void startRecording()}
              >
                {isUploadingVoice || isStartingRecording ? (
                  <LoaderCircle className="h-5 w-5 animate-spin" />
                ) : (
                  <Mic className="h-5 w-5" />
                )}
              </button>
            ) : null}
            <button
              type="submit"
              aria-label="Отправить"
              disabled={
                !value.trim() ||
                isSending ||
                isUploadingVoice ||
                isStartingRecording
              }
              className="flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-[var(--bf-accent)] text-[var(--bf-accent-ink)] transition-colors hover:brightness-110 active:scale-95 disabled:cursor-not-allowed disabled:opacity-60"
            >
              <SendHorizonal className="h-4 w-4" />
            </button>
          </>
        )}
      </div>
    </form>
  );
}
