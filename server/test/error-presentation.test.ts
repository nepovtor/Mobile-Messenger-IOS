import "reflect-metadata";
import assert from "node:assert/strict";
import test from "node:test";
import {
  Body,
  Controller,
  Get,
  HttpException,
  HttpStatus,
  InternalServerErrorException,
  Post,
  ServiceUnavailableException,
} from "@nestjs/common";
import { Test } from "@nestjs/testing";
import { IsString, MinLength } from "class-validator";
import request from "supertest";
import { configureApplication } from "../src/app";
import { appLogger } from "../src/modules/common/app-logger";

class NameDto {
  @IsString()
  @MinLength(2)
  displayName!: string;
}

@Controller("error-fixture")
class ErrorFixtureController {
  @Get("domain")
  domainError(): never {
    throw new HttpException(
      { code: "CANNOT_ADD_SELF", message: "Cannot add yourself" },
      HttpStatus.BAD_REQUEST,
    );
  }

  @Post("validation")
  validateInput(@Body() body: NameDto) {
    return body;
  }

  @Get("cooldown")
  cooldownError(): never {
    throw new HttpException(
      "Resend cooldown active. Try again in 23 seconds",
      HttpStatus.TOO_MANY_REQUESTS,
    );
  }

  @Get("verification")
  verificationError(): never {
    throw new ServiceUnavailableException("Verification provider unavailable");
  }

  @Get("message")
  messageError(): never {
    throw new InternalServerErrorException("Message operation failed");
  }

  @Get("provider")
  providerError(): never {
    throw new HttpException(
      {
        message: "Object storage failed: /private/test.sql",
        error: "Provider endpoint failure",
        details: { secret: "upstream-test-secret" },
      },
      HttpStatus.SERVICE_UNAVAILABLE,
    );
  }

  @Get("runtime")
  runtimeError(): never {
    throw new Error("Internal test details");
  }
}

test("HTTP errors remain actionable without leaking server internals", async (t) => {
  // Use the same application configuration and exception filter as the real
  // server, without constructing providers or connecting to a shared database.
  const module = await Test.createTestingModule({
    controllers: [ErrorFixtureController],
  }).compile();
  const app = module.createNestApplication();
  const diagnostics: Array<Record<string, unknown> | null> = [];
  const logger = t.mock.method(
    appLogger,
    "error",
    async (
      _context: string,
      _message: string,
      _error: unknown,
      meta: Record<string, unknown> | null = null,
    ) => {
      diagnostics.push(meta);
    },
  );
  t.after(async () => {
    await app.close();
    logger.mock.restore();
  });
  configureApplication(app, { requestLogging: false });
  await app.init();

  const api = request(app.getHttpServer());
  await t.test("preserves explicit business error code", async () => {
    const response = await api.get("/api/error-fixture/domain").expect(400);
    assert.deepEqual(response.body, {
      code: "CANNOT_ADD_SELF",
      message: "Cannot add yourself",
    });
  });

  await t.test(
    "preserves actionable input validation and successful DTOs",
    async () => {
      const invalid = await api
        .post("/api/error-fixture/validation")
        .send({ displayName: "" })
        .expect(400);
      assert.deepEqual(invalid.body.message, [
        "displayName must be longer than or equal to 2 characters",
      ]);
      const valid = await api
        .post("/api/error-fixture/validation")
        .send({ displayName: "Алиса" })
        .expect(201);
      assert.deepEqual(valid.body, { displayName: "Алиса" });
    },
  );

  await t.test("preserves resend cooldown recovery details", async () => {
    const response = await api.get("/api/error-fixture/cooldown").expect(429);
    assert.equal(
      response.body.message,
      "Resend cooldown active. Try again in 23 seconds",
    );
  });

  await t.test("preserves existing recoverable product messages", async () => {
    const verification = await api
      .get("/api/error-fixture/verification")
      .expect(503);
    assert.deepEqual(verification.body, {
      statusCode: 503,
      message: "Verification provider unavailable",
      error: "Service Unavailable",
    });
    const message = await api.get("/api/error-fixture/message").expect(500);
    assert.equal(message.body.message, "Message operation failed");
  });

  await t.test(
    "returns a retryable message for provider and runtime failures",
    async () => {
      for (const [route, status, error] of [
        ["provider", 503, "Service Unavailable"],
        ["runtime", 500, "Internal Server Error"],
      ] as const) {
        const response = await api
          .get(`/api/error-fixture/${route}`)
          .expect(status);
        assert.deepEqual(response.body, {
          statusCode: status,
          message: "Backend is unavailable. Please try again later.",
          error,
        });
        assert.doesNotMatch(
          response.text,
          /private|test\.sql|secret|Internal test details/,
        );
      }
      assert.equal(diagnostics.length, 4);
      assert.deepEqual(
        diagnostics.map((meta) => meta?.["statusCode"]),
        [503, 500, 503, 500],
      );
    },
  );

  await t.test("does not echo unmatched route path or query data", async () => {
    const response = await api
      .get("/api/private-test-path?token=private-test-query")
      .expect(404);
    assert.deepEqual(response.body, {
      statusCode: 404,
      message: "The requested resource was not found.",
      error: "Not Found",
    });
    assert.doesNotMatch(response.text, /private-test/);
  });
});
