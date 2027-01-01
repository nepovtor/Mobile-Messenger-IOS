import { Monitor, Moon, Sun } from "lucide-react";
import { useSyncExternalStore } from "react";
import {
  getThemePreference,
  setThemePreference,
  subscribeToTheme,
  type ThemePreference,
} from "@/shared/theme";

const themeOptions = [
  ["system", "Как в системе"],
  ["light", "Светлая"],
  ["dark", "Тёмная"],
] as const;
const icons = { system: Monitor, light: Sun, dark: Moon };

export function ThemeControl({ compact = false }: { compact?: boolean }) {
  const preference = useSyncExternalStore(
    subscribeToTheme,
    getThemePreference,
    () => "system" as const,
  );
  const Icon = icons[preference];
  return (
    <label
      className={
        compact
          ? "inline-flex min-w-0 items-center gap-2"
          : "flex min-w-0 flex-wrap items-center justify-between gap-2"
      }
    >
      <span className="inline-flex items-center gap-2 text-sm font-medium text-[var(--bf-text)]">
        <Icon
          className={
            compact
              ? "hidden h-4 w-4 text-[var(--bf-muted)] sm:block"
              : "h-4 w-4 text-[var(--bf-muted)]"
          }
          aria-hidden="true"
        />
        <span className={compact ? "sr-only" : undefined}>Тема</span>
      </span>
      <select
        aria-label="Тема"
        value={preference}
        onChange={(event) =>
          setThemePreference(event.target.value as ThemePreference)
        }
        className="min-h-11 max-w-full rounded-xl border border-[var(--bf-control-border)] bg-[var(--bf-control)] px-3 py-2 text-sm text-[var(--bf-text)]"
      >
        {themeOptions.map(([value, label]) => (
          <option value={value} key={value}>
            {label}
          </option>
        ))}
      </select>
    </label>
  );
}
