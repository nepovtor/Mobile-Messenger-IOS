import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import { Button } from "@/components/ui/Button";
import { InlineAlert } from "@/components/ui/InlineAlert";
import { Skeleton } from "@/components/ui/Skeleton";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

const themeCss = readFileSync(
  resolve(process.cwd(), "src/styles/globals.css"),
  "utf8",
);

type Theme = "light" | "dark";

function themeColor(theme: Theme, name: string) {
  const themeBlock =
    theme === "light"
      ? themeCss.match(/:root\[data-theme="light"\]\s*\{([^}]*)\}/)?.[1]
      : themeCss.match(/:root\s*\{([^}]*)\}/)?.[1];
  const token = themeBlock?.match(
    new RegExp(`--bf-${name}: #([0-9a-f]{6});`, "i"),
  );
  if (!token?.[1]) throw Error(`Missing ${theme} theme color: ${name}`);
  return token[1];
}

function relativeLuminance(hex: string) {
  const linear = [0, 2, 4].map((index) => {
    const channel = parseInt(hex.slice(index, index + 2), 16) / 255;
    return channel <= 0.04045
      ? channel / 12.92
      : Math.pow((channel + 0.055) / 1.055, 2.4);
  });
  return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722;
}

function contrastRatio(foreground: string, background: string) {
  const light = relativeLuminance(foreground);
  const dark = relativeLuminance(background);
  return (Math.max(light, dark) + 0.05) / (Math.min(light, dark) + 0.05);
}

afterEach(cleanup);

describe("shared UI accessibility", () => {
  const textPairs = [
    ["accent-ink", "accent"],
    ["accent-ink", "accent-hover"],
    ["text", "outgoing"],
    ["text", "incoming"],
    ["muted", "surface"],
    ["muted", "outgoing"],
    ["focus", "bg"],
    ["focus", "outgoing"],
    ["danger", "surface"],
    ["warning", "surface"],
    ["success", "surface"],
    ["info", "surface"],
    ["text", "sidebar"],
  ] as const;
  describe.each(["light", "dark"] as const)("%s mode", (theme) => {
    it.each(textPairs)(
      "maintains at least 4.5:1 contrast for %s on %s",
      (foreground, background) => {
        expect(
          contrastRatio(
            themeColor(theme, foreground),
            themeColor(theme, background),
          ),
        ).toBeGreaterThanOrEqual(4.5);
      },
    );
    it("maintains at least 3:1 for control boundary", () => {
      expect(
        contrastRatio(
          themeColor(theme, "control-border"),
          themeColor(theme, "control"),
        ),
      ).toBeGreaterThanOrEqual(3);
    });
  });

  it("exposes busy button state without adding decorative labels", () => {
    render(<Button isLoading>Отправить</Button>);
    const button = screen.getByRole("button", { name: "Отправить" });
    expect(button).toBeDisabled();
    expect(button).toHaveAttribute("aria-busy", "true");
    expect(button.querySelector('[aria-hidden="true"]')).toBeInTheDocument();
  });

  it("treats errors as alerts and non-blocking feedback as status", () => {
    render(
      <>
        <InlineAlert tone="danger">Ошибка</InlineAlert>
        <InlineAlert tone="success">Готово</InlineAlert>
      </>,
    );
    expect(screen.getByRole("alert")).toHaveTextContent("Ошибка");
    expect(screen.getByRole("status")).toHaveTextContent("Готово");
  });

  it("does not expose skeleton decoration to assistive technology", () => {
    const { container } = render(<Skeleton />);
    expect(container.firstElementChild).toHaveAttribute("aria-hidden", "true");
  });
});
