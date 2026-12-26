# Assets

## `icon.svg`

App icon (square master).

- Format: SVG (vector), 1024x1024 viewbox.
- Style: Apple-like app icon (rounded-rectangle, violet gradient, soft gloss) with a simple white glyph: display + remote signal + small sparkles.
- Use: app icon / avatar / favicon source.

## `logo.svg`

Logo lockup (icon + wordmark), used in the project README.

- Format: SVG (vector), 1200x320 viewbox.
- Wordmark: `HyprFixRemote` with Apple system sans-serif stack (`-apple-system`, SF Pro, Helvetica fallbacks) and tagline.
- Uses the same icon artwork as `icon.svg`.

Used in `../README.md`:

```md
<p align="center">
  <img src="assets/logo.svg" alt="HyprFixRemote logo" width="480">
</p>
```

Notes:
- Plain SVG only (no embedded raster images, no external fonts or scripts), so it renders on GitHub and works offline.
- For a PNG export (if needed): `rsvg-convert -w 1024 -h 1024 assets/icon.svg -o icon.png`
