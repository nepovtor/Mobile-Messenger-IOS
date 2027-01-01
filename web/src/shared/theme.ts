export type ThemePreference = "system" | "light" | "dark";

const storageKey = "backforth.appearance.v1";
const listeners = new Set<() => void>();
let remembered: ThemePreference | undefined;
let initialized = false;

export function getThemePreference(): ThemePreference {
  if (remembered) return remembered;
  try {
    const value = localStorage.getItem(storageKey);
    if (value === "system" || value === "dark" || value === "light")
      return value;
  } catch {
    // Appearance is optional; denied storage must not block the messenger.
  }
  return "system";
}

export function getResolvedTheme(): "light" | "dark" {
  const preference = getThemePreference();
  return preference === "system"
    ? window.matchMedia?.("(prefers-color-scheme: light)").matches
      ? "light"
      : "dark"
    : preference;
}

function syncTheme() {
  document.documentElement.dataset.theme = getResolvedTheme();
}

export function setThemePreference(preference: ThemePreference) {
  if (
    preference !== "system" &&
    preference !== "dark" &&
    preference !== "light"
  )
    return;
  remembered = preference;
  try {
    localStorage.setItem(storageKey, preference);
  } catch {
    // Retain the appearance for this browser session even with storage off.
  }
  syncTheme();
  listeners.forEach((listener) => listener());
}

export function subscribeToTheme(listener: () => void) {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

export function initializeTheme() {
  syncTheme();
  if (initialized) return;
  initialized = true;
  window
    .matchMedia?.("(prefers-color-scheme: light)")
    .addEventListener("change", () => {
      syncTheme();
      listeners.forEach((listener) => listener());
    });
  window.addEventListener("storage", (event) => {
    if (event.key !== storageKey) return;
    remembered = undefined;
    syncTheme();
    listeners.forEach((listener) => listener());
  });
}
