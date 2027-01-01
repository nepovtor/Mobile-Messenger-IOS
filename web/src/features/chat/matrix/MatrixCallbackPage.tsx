import { useEffect, useRef, useState } from "react";
import { LockKeyhole } from "lucide-react";
import "./matrixTrust.css";

export function MatrixCallbackPage() {
  const [delivered, setDelivered] = useState(false);
  const sent = useRef(false);
  useEffect(() => {
    if (sent.current) return;
    sent.current = true;
    const parameters = new URLSearchParams(window.location.hash.slice(1));
    window.history.replaceState(null, "", "/matrix/callback");
    if (!window.opener) return;
    window.opener.postMessage(
      {
        type: "matrix.oauth.callback",
        state: parameters.get("state"),
        code: parameters.get("code"),
      },
      window.location.origin,
    );
    setDelivered(true);
    window.close();
  }, []);
  return (
    <main className="mx-shell grid min-h-dvh place-items-center p-6">
      <section className="mx-card w-full max-w-md space-y-4 p-7">
        <LockKeyhole size={30} aria-hidden="true" className="mx-muted" />
        <h1 className="text-xl font-semibold">
          {delivered ? "Вернитесь в Backforth" : "Вернитесь в окно переписки"}
        </h1>
        <p role="status" className="mx-muted text-sm leading-6">
          {delivered
            ? "Ответ входа передан в защищённую переписку. Можно закрыть это окно."
            : "Если вход не продолжился, повторите его из Backforth."}
        </p>
      </section>
    </main>
  );
}
