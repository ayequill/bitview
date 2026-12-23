# Contrast report

WCAG 2.2 relative-luminance ratios, computed from [`tokens.json`](../../Packages/MDViewerKit/Sources/MDViewerKit/Themes/Resources/tokens.json). Floors: 4.5:1 for text (1.4.3), 3:1 for controls and graphics (1.4.11). Every pair passes.

| Theme | Appearance | Lowest text pair | Lowest non-text pair | Body text | Marks | Lowest text pair with Increase Contrast |
|---|---|---|---|---|---|---|
| Board | light | 4.61 (focusDim on codeBackground) | 3.04 (codeActiveBorder on codeBackground) | 15.96 | 5.33 | 7.01 |
| Board | dark | 4.54 (focusDim on codeBackground) | 4.04 (codeActiveBorder on codeBackground) | 12.70 | 7.73 | 7.01 |
| Galley | light | 4.54 (mark on inlineCodeBackground) | 3.48 (codeActiveBorder on codeBackground) | 14.65 | 5.17 | 7.01 |
| Galley | dark | 4.59 (focusDim on codeBackground) | 3.50 (codeActiveBorder on codeBackground) | 12.37 | 5.96 | 7.07 |
| Pad | light | 4.61 (focusDim on codeBackground) | 3.07 (linkUnderline on page) | 14.24 | 5.45 | 7.00 |
| Pad | dark | 4.66 (focusDim on codeBackground) | 3.94 (diagramNodeStroke on diagramNodeFill) | 12.50 | 7.88 | 7.00 |
| Plate | light | 6.70 (focusDim on codeBackground) | 4.83 (caret on codeBackground) | 21.00 | 8.79 | 7.03 |
| Plate | dark | 7.60 (focusDim on codeBackground) | 10.04 (caret on codeBackground) | 21.00 | 12.74 | 7.60 |

## Every pair

| Foreground | Background | Floor | Board light | Board dark | Galley light | Galley dark | Pad light | Pad dark | Plate light | Plate dark |
|---|---|---|---|---|---|---|---|---|---|---|
| text | page | 4.5 | 15.95 | 12.70 | 14.64 | 12.37 | 14.24 | 12.50 | 21.00 | 21.00 |
| heading | page | 4.5 | 17.71 | 15.04 | 16.73 | 14.89 | 16.18 | 14.90 | 21.00 | 21.00 |
| textSecondary | page | 4.5 | 6.83 | 7.74 | 7.13 | 7.30 | 6.78 | 7.39 | 12.75 | 14.32 |
| textFaint | page | 4.5 | 4.98 | 5.96 | 5.48 | 5.67 | 5.23 | 5.73 | 8.31 | 10.68 |
| link | page | 4.5 | 6.58 | 9.38 | 14.64 | 12.37 | 6.87 | 9.65 | 10.17 | 14.49 |
| mark | page | 4.5 | 5.33 | 7.73 | 5.16 | 5.95 | 5.45 | 7.88 | 8.78 | 12.74 |
| quoteText | page | 4.5 | 6.83 | 7.74 | 7.13 | 7.30 | 6.78 | 7.39 | 12.75 | 14.32 |
| focusDim | page | 4.5 | 4.97 | 5.05 | 5.01 | 5.12 | 5.00 | 5.18 | 7.33 | 8.71 |
| danger | page | 4.5 | 6.41 | 7.88 | 6.55 | 8.20 | 6.57 | 8.06 | 9.16 | 12.28 |
| alertNote | page | 4.5 | 6.58 | 9.38 | 7.22 | 9.13 | 6.80 | 9.26 | 10.17 | 14.49 |
| alertTip | page | 4.5 | 6.60 | 8.99 | 6.57 | 9.24 | 6.87 | 9.65 | 10.38 | 14.33 |
| alertImportant | page | 4.5 | 7.68 | 8.26 | 7.21 | 8.58 | 7.49 | 8.34 | 11.26 | 13.09 |
| alertWarning | page | 4.5 | 6.65 | 8.76 | 6.61 | 8.64 | 6.81 | 8.62 | 10.39 | 13.58 |
| alertCaution | page | 4.5 | 6.41 | 7.88 | 6.55 | 8.20 | 6.57 | 8.06 | 9.16 | 12.28 |
| syntaxPlain | codeBackground | 4.5 | 14.82 | 11.41 | 13.37 | 11.10 | 13.14 | 11.24 | 19.20 | 18.33 |
| syntaxKeyword | codeBackground | 4.5 | 6.61 | 7.47 | 6.90 | 7.41 | 6.62 | 7.44 | 9.48 | 11.32 |
| syntaxString | codeBackground | 4.5 | 6.14 | 8.08 | 5.99 | 8.29 | 6.28 | 8.32 | 9.49 | 12.51 |
| syntaxNumber | codeBackground | 4.5 | 6.18 | 7.87 | 6.03 | 7.75 | 6.28 | 7.75 | 9.50 | 11.86 |
| syntaxComment | codeBackground | 4.5 | 5.28 | 5.69 | 5.32 | 5.35 | 5.20 | 5.62 | 7.97 | 9.33 |
| syntaxType | codeBackground | 4.5 | 7.13 | 7.42 | 6.58 | 7.70 | 6.91 | 7.50 | 10.30 | 11.43 |
| syntaxFunction | codeBackground | 4.5 | 14.82 | 13.51 | 13.37 | 13.37 | 13.14 | 13.40 | 19.20 | 18.33 |
| syntaxProperty | codeBackground | 4.5 | 6.47 | 8.04 | 6.59 | 8.19 | 6.34 | 8.34 | 9.57 | 12.48 |
| syntaxPunctuation | codeBackground | 4.5 | 6.34 | 6.96 | 6.51 | 6.55 | 6.25 | 6.65 | 11.66 | 12.50 |
| mark | codeBackground | 4.5 | 4.95 | 6.94 | 4.71 | 5.35 | 5.02 | 7.08 | 8.03 | 11.12 |
| mark | inlineCodeBackground | 4.5 | 4.77 | 6.15 | 4.54 | 4.87 | 4.83 | 6.37 | 7.67 | 9.95 |
| text | inlineCodeBackground | 4.5 | 14.29 | 10.10 | 12.88 | 10.11 | 12.62 | 10.11 | 18.34 | 16.40 |
| link | inlineCodeBackground | 4.5 | 5.89 | 7.46 | 12.88 | 10.11 | 6.09 | 7.81 | 8.89 | 11.32 |
| focusDim | codeBackground | 4.5 | 4.61 | 4.54 | 4.57 | 4.59 | 4.61 | 4.66 | 6.70 | 7.60 |
| textSecondary | codeBackground | 4.5 | 6.34 | 6.96 | 6.51 | 6.55 | 6.25 | 6.65 | 11.66 | 12.50 |
| text | selection | 4.5 | 12.22 | 7.30 | 10.82 | 7.07 | 11.46 | 7.31 | 14.77 | 10.04 |
| text | selectionInactive | 4.5 | 12.78 | 8.36 | 12.40 | 8.88 | 11.99 | 8.37 | 15.49 | 11.36 |
| text | findMatch | 4.5 | 12.22 | 7.30 | 10.82 | 7.07 | 11.46 | 7.31 | 14.77 | 10.04 |
| findCurrentText | findCurrent | 4.5 | 6.70 | 10.20 | 14.64 | 12.37 | 7.55 | 10.64 | 10.17 | 14.49 |
| text | placeholderBackground | 4.5 | 14.82 | 11.41 | 13.37 | 11.10 | 13.14 | 11.24 | 19.20 | 18.33 |
| textSecondary | placeholderBackground | 4.5 | 6.34 | 6.96 | 6.51 | 6.55 | 6.25 | 6.65 | 11.66 | 12.50 |
| diagramText | diagramNodeFill | 4.5 | 14.82 | 10.68 | 13.37 | 10.40 | 13.14 | 10.40 | 19.20 | 18.33 |
| diagramText | diagramAccentFill | 4.5 | 12.22 | 7.30 | 10.82 | 7.07 | 11.46 | 7.31 | 14.77 | 10.04 |
| diagramText | diagramGroupFill | 4.5 | 15.49 | 11.86 | 14.00 | 11.67 | 13.69 | 11.82 | 21.00 | 21.00 |
| diagramText | page | 4.5 | 15.95 | 12.70 | 14.64 | 12.37 | 14.24 | 12.50 | 21.00 | 21.00 |
| diffAdded | diffAddedBackground | 4.5 | 5.70 | 7.79 | 6.19 | 7.53 | 5.82 | 7.55 | 8.81 | 10.58 |
| diffRemoved | diffRemovedBackground | 4.5 | 6.01 | 7.15 | 5.98 | 7.14 | 6.18 | 7.20 | 8.73 | 10.32 |
| caret | page | 3 | 3.97 | 8.19 | 14.64 | 12.37 | 3.95 | 8.06 | 5.28 | 11.50 |
| caret | codeBackground | 3 | 3.69 | 7.36 | 13.37 | 11.10 | 3.65 | 7.25 | 4.83 | 10.04 |
| focusRing | page | 3 | 3.97 | 8.19 | 7.13 | 7.30 | 3.95 | 8.06 | 5.28 | 11.50 |
| linkUnderline | page | 3 | 3.10 | 4.49 | 4.20 | 4.54 | 3.07 | 4.39 | 10.17 | 14.49 |
| checkboxBorder | page | 3 | 3.56 | 4.86 | 3.81 | 4.54 | 3.77 | 4.73 | 8.31 | 10.68 |
| checkboxFill | page | 3 | 5.33 | 7.73 | 14.64 | 12.37 | 5.45 | 7.88 | 8.78 | 12.74 |
| checkboxTick | checkboxFill | 3 | 5.43 | 8.41 | 14.64 | 12.37 | 5.98 | 8.68 | 8.78 | 12.74 |
| codeActiveBorder | page | 3 | 3.28 | 4.49 | 3.81 | 3.90 | 3.60 | 4.39 | 5.28 | 11.50 |
| codeActiveBorder | codeBackground | 3 | 3.04 | 4.04 | 3.48 | 3.50 | 3.32 | 3.95 | 4.83 | 10.04 |
| findCurrent | page | 3 | 6.58 | 9.38 | 14.64 | 12.37 | 6.87 | 9.65 | 10.17 | 14.49 |
| diagramNodeStroke | page | 3 | 4.22 | 4.86 | 4.20 | 4.54 | 4.18 | 4.73 | 12.75 | 14.32 |
| diagramNodeStroke | diagramNodeFill | 3 | 3.92 | 4.09 | 3.84 | 3.82 | 3.85 | 3.94 | 11.66 | 12.50 |
| diagramEdge | page | 3 | 5.45 | 6.34 | 5.48 | 5.95 | 5.23 | 6.25 | 12.75 | 14.32 |
