import {
  ArgumentsHost,
  Catch,
  ExceptionFilter,
  HttpException,
  HttpStatus,
} from "@nestjs/common";
import type { Request, Response } from "express";
import { STATUS_CODES } from "node:http";
import { appLogger, getSafeRoutePath } from "./app-logger";

type RequestWithLogContext = Request & {
  requestId?: string;
};

type ErrorResponseBody = {
  code?: unknown;
  error?: unknown;
  message?: unknown;
};

const RETRY_MESSAGE = "Backend is unavailable. Please try again later.";

// These are established, static product messages emitted by the server.
// Keep them compatible with existing auth, media and Matrix clients without
// forwarding arbitrary upstream/provider response bodies.
const SAFE_SERVER_MESSAGES = new Map<number, ReadonlySet<string>>([
  [HttpStatus.INTERNAL_SERVER_ERROR, new Set(["Message operation failed"])],
  [
    HttpStatus.SERVICE_UNAVAILABLE,
    new Set([
      "Verification provider unavailable",
      "Telegram pairing unavailable",
      "Voice message storage is unavailable",
      "Private media storage is not configured",
      "Private media storage is unavailable",
      "Matrix revocation is pending; retry later",
      "Matrix login is quarantined after revocation; retry later",
      "Matrix login unavailable; retry later",
    ]),
  ],
]);

function standardResponse(status: number, message: string) {
  return {
    statusCode: status,
    message,
    error: STATUS_CODES[status] ?? "Request failed",
  };
}

function clientErrorResponse(exceptionResponse: unknown, status: number) {
  const body =
    typeof exceptionResponse === "object" && exceptionResponse !== null
      ? (exceptionResponse as ErrorResponseBody)
      : undefined;
  const message =
    typeof exceptionResponse === "string" ? exceptionResponse : body?.message;

  if (status >= HttpStatus.INTERNAL_SERVER_ERROR) {
    // Server failures should explain recovery, not reveal private paths,
    // provider responses, SQL details, tokens, or arbitrary error fields.
    const safeMessage =
      typeof message === "string" &&
      SAFE_SERVER_MESSAGES.get(status)?.has(message)
        ? message
        : RETRY_MESSAGE;
    return standardResponse(status, safeMessage);
  }

  if (
    status === HttpStatus.NOT_FOUND &&
    typeof message === "string" &&
    /^Cannot [A-Z]+(?:\s|$)/.test(message)
  ) {
    // Nest's default unmatched-route message echoes the raw request URL.
    return standardResponse(status, "The requested resource was not found.");
  }

  // Preserve explicit application error codes/details and validation arrays
  // for existing clients, including the exact resend-cooldown text.
  if (body) return body;
  return {
    statusCode: status,
    message:
      typeof message === "string"
        ? message
        : "The request could not be completed.",
    error: HttpStatus[status],
  };
}

function normalizeErrorCode(value: unknown): string | null {
  if (typeof value !== "string") {
    return null;
  }
  const normalized = value
    .trim()
    .toUpperCase()
    .replace(/[^A-Z0-9_]+/g, "_")
    .replace(/^_+|_+$/g, "");
  return normalized && normalized.length <= 80 ? normalized : null;
}

export function getExceptionErrorCode(
  exceptionResponse: unknown,
  status: number,
): string {
  if (typeof exceptionResponse === "object" && exceptionResponse !== null) {
    const body = exceptionResponse as ErrorResponseBody;
    const explicitCode =
      normalizeErrorCode(body.code) ?? normalizeErrorCode(body.error);
    if (explicitCode) {
      return explicitCode;
    }
  }
  return `HTTP_${status}`;
}

@Catch()
export class GlobalExceptionFilter implements ExceptionFilter {
  catch(exception: unknown, host: ArgumentsHost): void {
    const ctx = host.switchToHttp();
    const response = ctx.getResponse<Response>();
    const request = ctx.getRequest<RequestWithLogContext>();

    if (exception instanceof HttpException) {
      const status = exception.getStatus();
      const exceptionResponse = exception.getResponse();
      const errorCode = getExceptionErrorCode(exceptionResponse, status);
      (response.locals as { errorCode?: string }).errorCode = errorCode;

      if (status >= HttpStatus.INTERNAL_SERVER_ERROR) {
        void appLogger.error("http", "Unhandled HTTP exception", exception, {
          requestId: request.requestId ?? null,
          method: request.method,
          route: getSafeRoutePath(request),
          statusCode: status,
          errorCode,
        });
      }

      response
        .status(status)
        .json(clientErrorResponse(exceptionResponse, status));
      return;
    }

    const errorCode = "INTERNAL_SERVER_ERROR";
    (response.locals as { errorCode?: string }).errorCode = errorCode;
    void appLogger.error(
      "http",
      exception instanceof Error
        ? "Unhandled runtime error"
        : "Unknown runtime error",
      exception,
      {
        requestId: request.requestId ?? null,
        method: request.method,
        route: getSafeRoutePath(request),
        statusCode: HttpStatus.INTERNAL_SERVER_ERROR,
        errorCode,
      },
    );
    response
      .status(HttpStatus.INTERNAL_SERVER_ERROR)
      .json(standardResponse(HttpStatus.INTERNAL_SERVER_ERROR, RETRY_MESSAGE));
  }
}
