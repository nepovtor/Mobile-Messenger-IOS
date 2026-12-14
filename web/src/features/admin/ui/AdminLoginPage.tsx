import { ArrowLeft } from "lucide-react";
import { useState } from "react";
import { Link } from "react-router-dom";
import { Button } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import { InlineAlert } from "@/components/ui/InlineAlert";
import { Input } from "@/components/ui/Input";
import { adminStore } from "@/features/admin/model/adminStore";

export function AdminLoginPage() {
  const { login, isLoading, error, clearError } = adminStore();
  const [loginValue, setLoginValue] = useState("");
  const [password, setPassword] = useState("");

  return (
    <div className="app-page app-page--admin px-4 py-8 sm:px-6 sm:py-10">
      <div className="relative z-10 mx-auto flex min-h-[calc(100vh-4rem)] max-w-6xl items-center justify-center">
        <div className="w-full max-w-[420px]">
          <Card className="app-shell p-6 sm:p-8">
            <form
              className="space-y-5"
              onSubmit={async (event) => {
                event.preventDefault();
                clearError();
                await login({
                  login: loginValue.trim(),
                  password,
                });
              }}
            >
              <div className="space-y-3">
                <h1 className="text-2xl font-semibold text-white">
                  Вход для администратора
                </h1>
                <p className="text-sm leading-7 text-slate-400">
                  Используйте отдельную учётную запись администратора.
                </p>
              </div>

              <div className="space-y-2">
                <label
                  className="text-sm font-medium text-white"
                  htmlFor="admin-login"
                >
                  Логин
                </label>
                <Input
                  id="admin-login"
                  aria-label="Admin login"
                  value={loginValue}
                  onChange={(event) => setLoginValue(event.target.value)}
                  autoComplete="username"
                />
              </div>

              <div className="space-y-2">
                <label
                  className="text-sm font-medium text-white"
                  htmlFor="admin-password"
                >
                  Пароль
                </label>
                <Input
                  id="admin-password"
                  aria-label="Admin password"
                  type="password"
                  value={password}
                  onChange={(event) => setPassword(event.target.value)}
                  autoComplete="current-password"
                />
              </div>

              {error ? (
                <InlineAlert tone="danger" title="Admin sign-in">
                  {error}
                </InlineAlert>
              ) : null}

              <Button
                block
                size="lg"
                isLoading={isLoading}
                disabled={isLoading || !loginValue.trim() || !password.trim()}
              >
                Открыть админку
              </Button>
            </form>
          </Card>
          <Link
            to="/"
            className="mt-4 inline-flex min-h-11 items-center gap-2 text-sm text-slate-300 hover:text-white"
          >
            <ArrowLeft className="h-4 w-4" aria-hidden="true" />К обычному входу
          </Link>
        </div>
      </div>
    </div>
  );
}
