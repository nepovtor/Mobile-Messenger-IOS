import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { ThemeControl } from "./ThemeControl";
import {
  getResolvedTheme,
  initializeTheme,
  setThemePreference,
} from "@/shared/theme";

let systemLight = false;
let mediaListener: (() => void) | undefined;
const media = {
  get matches() {
    return systemLight;
  },
  addEventListener: vi.fn((_kind: string, listener: () => void) => {
    mediaListener = listener;
  }),
};

describe("Backforth appearance", () => {
  beforeEach(() => {
    vi.stubGlobal("matchMedia", () => media);
    systemLight = false;
    setThemePreference("system");
    initializeTheme();
  });
  afterEach(() => {
    cleanup();
    vi.unstubAllGlobals();
  });

  it("switches light and dark without requesting account or network access", () => {
    render(<ThemeControl />);
    const select = screen.getByRole("combobox", { name: "Тема" });
    fireEvent.change(select, { target: { value: "light" } });
    expect(document.documentElement.dataset.theme).toBe("light");
    expect(localStorage.getItem("backforth.appearance.v1")).toBe("light");
    fireEvent.change(select, { target: { value: "dark" } });
    expect(document.documentElement.dataset.theme).toBe("dark");
    expect(select).toHaveValue("dark");
  });

  it("follows system appearance and keeps the account-independent preference", () => {
    systemLight = true;
    mediaListener?.();
    expect(getResolvedTheme()).toBe("light");
    expect(document.documentElement.dataset.theme).toBe("light");
    setThemePreference("dark");
    expect(getResolvedTheme()).toBe("dark");
    expect(document.documentElement.dataset.theme).toBe("dark");
  });
});
