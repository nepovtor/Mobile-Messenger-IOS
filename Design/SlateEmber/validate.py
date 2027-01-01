#!/usr/bin/env python3
"""Validate the shared design reference (no external dependencies).

The product implementations remain native SwiftUI and CSS; this manifest
documents their intended semantic roles, without silently switching a theme.
"""
import argparse
import json
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
data = json.loads((HERE / "tokens.json").read_text(encoding="utf-8"))

def luminance(hex_value: str) -> float:
    if not re.fullmatch(r"#[0-9A-Fa-f]{6}", hex_value):
        raise ValueError(f"Expected opaque RGB token, found {hex_value!r}")
    channels = [int(hex_value[index : index + 2], 16) / 255 for index in (1, 3, 5)]
    linear = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in channels]
    return sum(component * weight for component, weight in zip(linear, (0.2126, 0.7152, 0.0722)))

def contrast(foreground: str, background: str) -> float:
    lighter, darker = sorted((luminance(foreground), luminance(background)), reverse=True)
    return (lighter + 0.05) / (darker + 0.05)

def kebab(name: str) -> str:
    return re.sub(r"([A-Z])", lambda match: "-" + match.group(1).lower(), name)

def css_reference() -> str:
    sections = ["/* Generated from tokens.json; run python3 validate.py --write. */"]
    for mode, colors in data["palette"].items():
        body = [f"  --bf-{kebab(role)}: {value};" for role, value in colors.items()]
        sections.append(f'[data-theme="{mode}"] {{\n' + "\n".join(body) + "\n}")
    lines = [f"  --bf-space-{size}: {size}px;" for size in data["space"]]
    lines.extend(f"  --bf-radius-{name}: {size}px;" for name, size in data["radius"].items())
    lines.extend(f"  --bf-type-{kebab(name)}: {size}px;" for name, size in data["type"].items())
    lines.append(f'  --bf-touch: {data["touch"]}px;')
    lines.extend(f"  --bf-motion-{name}: {duration}ms;" for name, duration in data["motion"].items())
    sections.append(":root {\n" + "\n".join(lines) + "\n}")
    return "\n\n".join(sections) + "\n"

def check_contrast() -> None:
    text_pairs = [
        ("text", "background"), ("text", "sidebar"), ("text", "surface"),
        ("text", "raised"), ("text", "control"), ("text", "selected"),
        ("text", "bubbleIncoming"), ("muted", "background"),
        ("muted", "sidebar"), ("muted", "surface"), ("muted", "raised"),
        ("muted", "bubbleOwn"), ("muted", "bubbleIncoming"),
        ("ownInk", "bubbleOwn"), ("actionInk", "action"),
        ("actionInk", "actionHover"),
        *((role, "surface") for role in ("info", "success", "warning", "danger")),
    ]
    graphical_pairs = [
        ("focus", "background"), ("focus", "surface"), ("focus", "control"),
        ("controlBorder", "control"), ("selectedEdge", "selected"),
    ]
    palettes = data["palette"]
    assert set(palettes["dark"]) == set(palettes["light"]), "Semantic roles differ across themes"
    assert data["touch"] >= 44, "Touch target below design minimum"
    count = 0
    for mode, palette in palettes.items():
        for value in palette.values():
            luminance(value)
        for pairs, threshold in ((text_pairs, 4.5), (graphical_pairs, 3.0)):
            for fg, bg in pairs:
                ratio = contrast(palette[fg], palette[bg])
                if ratio < threshold:
                    raise AssertionError(f"{mode}: {fg} on {bg}: {ratio:.2f}:1 < {threshold}:1")
                count += 1
        print(f"{mode}: all {len(text_pairs)} text and {len(graphical_pairs)} graphical contrast pairs pass")
    print(f"Validated {count} contrasts, palette parity, and touch target.")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="regenerate the reference CSS")
    args = parser.parse_args()
    check_contrast()
    expected = css_reference()
    css_path = HERE / "preview-tokens.css"
    if args.write:
        css_path.write_text(expected, encoding="utf-8")
    elif not css_path.exists() or css_path.read_text(encoding="utf-8") != expected:
        raise SystemExit("preview-tokens.css is stale; run python3 validate.py --write")
