# Follow client UI guidelines

One rule covers most cases: **pages describe structure, the theme describes looks.**
Light and dark must come from the same code path.

## Color

- Use `context.followTokens` (or `Theme.of(context).colorScheme`, which is built from it).
- Do not write `isDark ? Colors.white : …`. `textPrimary`, `textSecondary`, `brandPrimary`, `surface` and `error` already resolve per brightness.
- Raw `Color(0x…)` values are only allowed in `follow_theme_tokens.dart` (enforced by a test).
- Inside the player, accents come from `PlayerPalette`: `primaryControl` for the main button and `progress` for every slider.
- Fade gradients to the *same* color with alpha 0. `Colors.transparent` is transparent black and turns grey in light mode.

## Shape and type

| Element | Token |
| --- | --- |
| Inputs, list rows | `radiusInput` (12) |
| Cards, popup menus | `radiusCard` (16) |
| Sheets, dialogs | `radiusPanel` (24), set by the theme |
| Tap targets | `minimumTapTarget` (48) |

Take text styles from `Theme.of(context).textTheme`. Do not set `shape` or `backgroundColor` on individual sheets and dialogs.

## Sheets and dialogs

- Choosing from a list: `showAppSheet` + `AppSheet` + `AppSheetOption`. It is a bottom sheet on phones and a dialog at desktop widths.
- Typing or confirming: `AlertDialog`, unstyled.
- Audio quality: `showAudioQualityPicker`, in both the player and settings. It always rises from the bottom, with its options centered in one row.
- Server address: `showServerAddressDialog`, in both login and settings.

## Keyboard

A full-page text field must not resize its page. Set `resizeToAvoidBottomInset: false`, add `viewInsets.bottom` to the scroll padding, and use `maintainBottomViewPadding: true` on bottom bars. Otherwise the page, and the one under it, move while the keyboard closes.

For a centered form, use `AuroraBackground(avoidKeyboard: true)` instead of scroll padding: the form moves up and the backdrop stays still.

## Backgrounds and transitions

- Page scaffolds use `followTokens.background`, never `Colors.transparent`.
- Page transitions blend over that same color (set in `AppTheme`). Bottom tabs switch without a fade, because half-transparent glass looks washed out.
- `WindowBackground` keeps the native Android window in the app's color. If `background` changes, also update `res/values/colors.xml` and `res/values-night/colors.xml`.

## Player

- Lyrics replace the full control deck with the mini player bar. Tapping the bar brings the full controls back.
- The top-left button always closes the player. System back steps out of lyrics, the queue or the gallery first.

## Gestures

Every release decision goes through `shouldCommitDrag` (`lib/shared/gestures/drag_commit.dart`). It projects the release velocity, ignores micro-flicks, and cancels when the user flicks back.

| Player gesture | Threshold |
| --- | --- |
| Record up/down (next/previous) | 30% of the record page |
| Record left/right, lyrics back | 56 px |
| Pull down the player to close it | 16% of screen height |
| Open / close the playlist gallery | 88 px / 64 px |

A cancelled drag must animate back, and dragging past the end of the queue must meet resistance.
