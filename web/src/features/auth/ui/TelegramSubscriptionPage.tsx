import clsx from "clsx";
import {
  ArrowLeft,
  BadgeCheck,
  Crown,
  LockKeyhole,
  MapPinned,
  ShieldCheck,
  Sparkles,
  Users,
  Zap,
} from "lucide-react";
import { useEffect, useMemo, useState } from "react";
import { appConfig } from "@/config/api";
import { Badge } from "@/components/ui/Badge";
import { Button } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import { InlineAlert } from "@/components/ui/InlineAlert";

type PlanID = "starter" | "team" | "business";

const plans: Array<{
  id: PlanID;
  name: string;
  price: string;
  audience: string;
  accentClassName: string;
  features: string[];
}> = [
  {
    id: "starter",
    name: "Starter",
    price: "$4.99 / month",
    audience: "Для личного использования и базового доступа",
    accentClassName: "border-[var(--bf-border)] bg-[var(--bf-surface)]",
    features: [
      "личные диалоги и карта",
      "быстрый старт из Telegram",
      "приоритетная авторизация",
    ],
  },
  {
    id: "team",
    name: "Team",
    price: "$14.99 / month",
    audience: "Для команд, дежурных и небольших рабочих групп",
    accentClassName: "border-[var(--bf-border)] bg-[var(--bf-surface)]",
    features: [
      "общие пространства команды",
      "расширенные сценарии карты",
      "быстрое подключение участников",
    ],
  },
  {
    id: "business",
    name: "Business",
    price: "$39 / month",
    audience: "Для ops, monitoring и admin-сценариев",
    accentClassName: "border-[var(--bf-border)] bg-[var(--bf-surface)]",
    features: [
      "расширенные роли и контроль",
      "отдельная admin-среда",
      "приоритетная поддержка",
    ],
  },
];

const benefits = [
  {
    icon: Sparkles,
    title: "Mini app in Telegram",
    description:
      "Открывается прямо из бота и остаётся частью основного потока пользователя.",
  },
  {
    icon: ShieldCheck,
    title: "Clean access flow",
    description:
      "Выбор доступа вынесен в отдельный экран и не перегружает сценарий логина.",
  },
  {
    icon: MapPinned,
    title: "Product scenarios",
    description:
      "Показывает ценность тарифов для chat, geo и admin use cases без лишнего шума.",
  },
  {
    icon: Users,
    title: "Team segmentation",
    description: "Есть понятные уровни для personal, team и business-контуров.",
  },
] as const;

function getBotDeepLink(plan: PlanID) {
  const botUrl = appConfig.telegramBotUrl;
  return botUrl ? `${botUrl}?start=subscription_${plan}` : null;
}

function getInitialPlan(): PlanID {
  const params = new URLSearchParams(window.location.search);
  const plan = params.get("plan");
  if (plan === "starter" || plan === "team" || plan === "business") {
    return plan;
  }
  return "team";
}

export function TelegramSubscriptionPage() {
  const [selectedPlan, setSelectedPlan] = useState<PlanID>(getInitialPlan);

  useEffect(() => {
    const telegramWebApp = (
      window as Window & {
        Telegram?: {
          WebApp?: {
            ready?: () => void;
            expand?: () => void;
            close?: () => void;
          };
        };
      }
    ).Telegram?.WebApp;

    telegramWebApp?.ready?.();
    telegramWebApp?.expand?.();
  }, []);

  const activePlan = useMemo(
    () => plans.find((plan) => plan.id === selectedPlan) ?? plans[1],
    [selectedPlan],
  );

  function handleClose() {
    const telegramWebApp = (
      window as Window & {
        Telegram?: {
          WebApp?: {
            close?: () => void;
          };
        };
      }
    ).Telegram?.WebApp;

    if (telegramWebApp?.close) {
      telegramWebApp.close();
      return;
    }

    const deepLink = getBotDeepLink(activePlan.id);
    if (deepLink) {
      window.location.href = deepLink;
      return;
    }

    window.location.href = "/";
  }

  return (
    <div className="app-page app-page--telegram px-4 py-5 sm:px-6 sm:py-8">
      <div className="relative z-10 mx-auto max-w-6xl space-y-5">
        <header className="flex flex-wrap items-start justify-between gap-4">
          <div className="space-y-4">
            <div className="flex flex-wrap gap-2">
              <Badge tone="success">Telegram Mini App</Badge>
              <Badge tone="warning">Access tiers</Badge>
              <Badge tone="neutral">Backforth Плюс</Badge>
            </div>

            <div className="space-y-3">
              <h1 className="text-4xl font-semibold tracking-tight text-[var(--bf-text)] sm:text-6xl">
                Telegram Access Hub
              </h1>
              <p className="max-w-3xl text-sm leading-7 text-[var(--bf-text)] sm:text-base">
                Отдельный экран для выбора тарифа, преимуществ и быстрого
                возврата в бот без перегруза основного сценария авторизации.
              </p>
            </div>
          </div>

          <Button variant="secondary" onClick={handleClose}>
            <ArrowLeft className="h-4 w-4" />
            Вернуться в Telegram
          </Button>
        </header>

        <InlineAlert tone="info" title="Как работает этот экран">
          Выбор плана передаст обратно в Telegram нужный `start`-параметр.
          Полноценный checkout в этой сборке ещё не подключён.
        </InlineAlert>

        <div className="grid gap-5 xl:grid-cols-[minmax(0,1.2fr)_440px]">
          <section className="space-y-5">
            <Card className="app-shell overflow-hidden border-[var(--bf-border)] p-6 sm:p-8">
              <div className="flex flex-wrap items-center justify-between gap-3">
                <div>
                  <p className="text-xs uppercase tracking-[0.24em] text-sky-200/80">
                    Featured plan
                  </p>
                  <h2 className="mt-3 text-3xl font-semibold text-[var(--bf-text)]">
                    {activePlan.name}
                  </h2>
                  <p className="mt-2 text-lg text-[var(--bf-text)]">
                    {activePlan.price}
                  </p>
                  <p className="mt-2 text-sm leading-6 text-[var(--bf-muted)]">
                    {activePlan.audience}
                  </p>
                </div>
                <div className="rounded-[26px] border border-[var(--bf-border)] bg-[var(--bf-hover)] p-4">
                  <Crown className="h-9 w-9 text-[var(--bf-warning)]" />
                </div>
              </div>

              <div className="mt-6 grid gap-3 sm:grid-cols-3">
                {activePlan.features.map((feature) => (
                  <div
                    key={feature}
                    className="rounded-2xl border border-[var(--bf-border)] bg-[var(--bf-hover)] px-4 py-3 text-sm leading-6 text-[var(--bf-text)]"
                  >
                    {feature}
                  </div>
                ))}
              </div>

              <div className="mt-6 flex flex-wrap gap-3">
                <Button
                  onClick={() => {
                    const deepLink = getBotDeepLink(activePlan.id);
                    if (deepLink) {
                      window.location.href = deepLink;
                    }
                  }}
                >
                  <Zap className="h-4 w-4" />
                  Продолжить с {activePlan.name}
                </Button>
                <Button variant="secondary" onClick={handleClose}>
                  <BadgeCheck className="h-4 w-4" />
                  Вернуться в чат
                </Button>
              </div>
            </Card>

            <div className="grid gap-4 md:grid-cols-2">
              {benefits.map((benefit) => {
                const Icon = benefit.icon;
                return (
                  <Card
                    key={benefit.title}
                    className="app-shell border-[var(--bf-border)] p-5"
                  >
                    <div className="w-fit rounded-2xl border border-[var(--bf-border)] bg-[var(--bf-hover)] p-3">
                      <Icon className="h-5 w-5 text-sky-200" />
                    </div>
                    <h3 className="mt-4 text-lg font-semibold text-[var(--bf-text)]">
                      {benefit.title}
                    </h3>
                    <p className="mt-2 text-sm leading-6 text-[var(--bf-muted)]">
                      {benefit.description}
                    </p>
                  </Card>
                );
              })}
            </div>
          </section>

          <aside className="space-y-4">
            <Card className="app-shell p-5">
              <div className="flex items-start gap-3">
                <div className="flex h-12 w-12 items-center justify-center rounded-[18px] border border-[var(--bf-border)] bg-[var(--bf-hover)]">
                  <LockKeyhole className="h-5 w-5 text-[var(--bf-warning)]" />
                </div>
                <div>
                  <h2 className="text-lg font-semibold text-[var(--bf-text)]">
                    Clean upgrade flow
                  </h2>
                  <p className="mt-2 text-sm leading-6 text-[var(--bf-muted)]">
                    Пользователь выбирает нужный уровень доступа, а бот
                    продолжает сценарий уже с нужным контекстом.
                  </p>
                </div>
              </div>
            </Card>

            {plans.map((plan) => (
              <button
                key={plan.id}
                type="button"
                className={clsx(
                  "app-shell w-full cursor-pointer border p-5 text-left transition hover:-translate-y-0.5 hover:border-[var(--bf-control-border)]",
                  "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[var(--bf-focus)]",
                  plan.accentClassName,
                  selectedPlan === plan.id &&
                    "ring-2 ring-[var(--bf-control-border)]",
                )}
                onClick={() => setSelectedPlan(plan.id)}
              >
                <div className="flex items-start justify-between gap-3">
                  <div>
                    <p className="text-sm uppercase tracking-[0.18em] text-[var(--bf-muted)]">
                      {plan.name}
                    </p>
                    <p className="mt-2 text-2xl font-semibold text-[var(--bf-text)]">
                      {plan.price}
                    </p>
                    <p className="mt-2 text-sm leading-6 text-[var(--bf-text)]">
                      {plan.audience}
                    </p>
                  </div>
                  {selectedPlan === plan.id ? (
                    <Badge tone="success">Selected</Badge>
                  ) : null}
                </div>

                <div className="mt-4 space-y-2">
                  {plan.features.map((feature) => (
                    <div
                      key={feature}
                      className="rounded-2xl border border-[var(--bf-border)] bg-[var(--bf-control)] px-3 py-2 text-sm text-[var(--bf-text)]"
                    >
                      {feature}
                    </div>
                  ))}
                </div>
              </button>
            ))}
          </aside>
        </div>
      </div>
    </div>
  );
}
