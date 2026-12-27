# Assets

## `icon.svg` / `icon.png`

App icon (square).

- `icon.svg`: vector master (1024x1024), violet Apple-like style.
- `icon.png`: exported PNG (1024x1024).

## `hyprfixremote.png`

Logo image used in the project README.

- PNG, 640x640 (displayed smaller in README).

Used in `../README.md`:

```md
<img src="assets/hyprfixremote.png" alt="HyprFixRemote logo" width="280" />
```

Notes:
- Keep SVGs/exports as plain assets (no external fonts or scripts).
- Regenerate PNGs with: `rsvg-convert -w 1024 -h 1024 assets/icon.svg -o assets/icon.png`
