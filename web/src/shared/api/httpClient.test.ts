import { beforeEach, describe, expect, it, vi } from "vitest";
import {
  ApiError,
  httpRequest,
  registerUnauthorizedHandler,
} from "@/shared/api/httpClient";
import {
  clearLegacyAccessToken,
  setLegacyAccessToken,
} from "@/shared/auth/legacySession";

describe("httpRequest", () => {
  beforeEach(() => {
    clearLegacyAccessToken();
    vi.restoreAllMocks();
    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue({
        ok: true,
        status: 200,
        text: async () => "{}",
      }),
    );
  });

  it("preserves backend error status, code, message, and details", async () => {
    const warningSpy = vi.spyOn(console, "warn").mockImplementation(() => {});

    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue({
        ok: false,
        status: 503,
        text: async () =>
          JSON.stringify({
            code: "TELEGRAM_PAIRING_UNAVAILABLE",
            message: "Telegram pairing unavailable",
            details: {
              provider: "telegram",
            },
          }),
      }),
    );

    await expect(
      httpRequest("/auth/telegram/pairing", {
        authMode: "none",
      }),
    ).rejects.toMatchObject({
      status: 503,
      code: "TELEGRAM_PAIRING_UNAVAILABLE",
      message: "Telegram pairing unavailable",
      backendMessage: "Telegram pairing unavailable",
      details: {
        provider: "telegram",
      },
    } satisfies Partial<ApiError>);

    expect(warningSpy).toHaveBeenCalled();
  });

  it("uses cookie credentials without adding an authorization header", async () => {
    await httpRequest("/auth/me");

    const requestInit = vi.mocked(fetch).mock.calls[0]?.[1];
    expect(requestInit?.credentials).toBe("include");
    const headers = new Headers(requestInit?.headers);
    expect(headers.has("Authorization")).toBe(false);
    expect(headers.get("X-Client-Platform")).toBe("web");
  });

  it("uses an in-memory bearer token only for a legacy user session", async () => {
    setLegacyAccessToken("legacy-access-token");

    await httpRequest("/auth/me");

    const requestInit = vi.mocked(fetch).mock.calls[0]?.[1];
    const headers = new Headers(requestInit?.headers);
    expect(headers.get("Authorization")).toBe("Bearer legacy-access-token");
  });

  it("refreshes an expired cookie session once and retries the request", async () => {
    vi.stubGlobal(
      "fetch",
      vi
        .fn()
        .mockResolvedValueOnce({
          ok: false,
          status: 401,
          text: async () => JSON.stringify({ message: "Unauthorized" }),
        })
        .mockResolvedValueOnce({
          ok: true,
          status: 204,
          text: async () => "",
        })
        .mockResolvedValueOnce({
          ok: true,
          status: 200,
          text: async () => JSON.stringify({ userID: "user-1" }),
        }),
    );

    await expect(httpRequest("/auth/me")).resolves.toEqual({
      userID: "user-1",
    });

    const calls = vi.mocked(fetch).mock.calls;
    expect(calls.map(([url]) => String(url))).toEqual([
      expect.stringMatching(/\/auth\/me$/),
      expect.stringMatching(/\/auth\/refresh$/),
      expect.stringMatching(/\/auth\/me$/),
    ]);
    expect(calls.every(([, init]) => init?.credentials === "include")).toBe(
      true,
    );
  });

  it("uses the isolated admin refresh endpoint for admin requests", async () => {
    vi.stubGlobal(
      "fetch",
      vi
        .fn()
        .mockResolvedValueOnce({
          ok: false,
          status: 401,
          text: async () => JSON.stringify({ message: "Unauthorized" }),
        })
        .mockResolvedValueOnce({
          ok: true,
          status: 204,
          text: async () => "",
        })
        .mockResolvedValueOnce({
          ok: true,
          status: 200,
          text: async () => JSON.stringify({ login: "operator" }),
        }),
    );

    await httpRequest("/admin/me", { authMode: "admin" });

    expect(vi.mocked(fetch).mock.calls.map(([url]) => String(url))).toEqual([
      expect.stringMatching(/\/admin\/me$/),
      expect.stringMatching(/\/admin\/refresh$/),
      expect.stringMatching(/\/admin\/me$/),
    ]);
  });

  it("preserves an internal server message for higher-level error mapping", async () => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue({
        ok: false,
        status: 500,
        text: async () =>
          JSON.stringify({
            statusCode: 500,
            message: "Internal server error",
          }),
      }),
    );

    await expect(
      httpRequest("/boom", {
        authMode: "none",
      }),
    ).rejects.toMatchObject({
      status: 500,
      message: "Internal server error",
      backendMessage: "Internal server error",
    });
  });

  it("marks network failures as errors without an HTTP status", async () => {
    vi.stubGlobal("fetch", vi.fn().mockRejectedValue(new TypeError("offline")));

    await expect(
      httpRequest("/auth/request", {
        authMode: "none",
      }),
    ).rejects.toMatchObject({
      status: 0,
      message: "Network error. Please check your connection.",
    });
  });

  it("does not refresh or replay a request after its session is cancelled", async () => {
    const controller = new AbortController();
    let respond!: (response: Response) => void;
    vi.stubGlobal(
      "fetch",
      vi.fn().mockImplementation(
        () =>
          new Promise<Response>((resolve) => {
            respond = resolve;
          }),
      ),
    );
    const pending = httpRequest("/chats", { signal: controller.signal });
    controller.abort();
    respond({ ok: false, status: 401, text: async () => "{}" } as Response);
    await expect(pending).rejects.toMatchObject({ status: 0 });
    expect(vi.mocked(fetch)).toHaveBeenCalledTimes(1);
  });

  it("does not retry a cancelled request even when a refresh was already in flight", async () => {
    const controller = new AbortController();
    let respondRefresh!: (response: Response) => void;
    let refreshStarted!: () => void;
    const started = new Promise<void>((resolve) => {
      refreshStarted = resolve;
    });
    vi.stubGlobal(
      "fetch",
      vi
        .fn()
        .mockResolvedValueOnce({
          ok: false,
          status: 401,
          text: async () => "{}",
        })
        .mockImplementationOnce(
          () =>
            new Promise<Response>((resolve) => {
              respondRefresh = resolve;
              refreshStarted();
            }),
        ),
    );
    const pending = httpRequest("/chats", { signal: controller.signal });
    await started;
    controller.abort();
    respondRefresh({ ok: true, status: 204, text: async () => "" } as Response);
    await expect(pending).rejects.toMatchObject({ status: 0 });
    expect(vi.mocked(fetch)).toHaveBeenCalledTimes(2);
  });
  it("does not raise a global auth error for an anonymous cold session probe", async () => {
    const unauthorized = vi.fn();
    registerUnauthorizedHandler("user", unauthorized);
    try {
      vi.stubGlobal(
        "fetch",
        vi.fn().mockResolvedValue({
          ok: false,
          status: 401,
          text: async () => JSON.stringify({ message: "Unauthorized" }),
        }),
      );
      await expect(
        httpRequest("/auth/me", { notifyUnauthorized: false }),
      ).rejects.toMatchObject({ status: 401 });
      expect(unauthorized).not.toHaveBeenCalled();
      await expect(httpRequest("/chats")).rejects.toMatchObject({
        status: 401,
      });
      expect(unauthorized).toHaveBeenCalledOnce();
    } finally {
      registerUnauthorizedHandler("user", () => undefined);
    }
  });
});
