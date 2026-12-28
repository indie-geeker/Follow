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

## Empty, failed and loading

- Every state stands in the middle of the space it fills, across and down: `AppStateView` for empty and failed, `AppLoadingView` for loading. Never write one as text at the top of a page.
- Wrap it in `RefreshableState` when the page can be pulled down to reload. It also keeps the state clear of the dock.
- Home keeps its shelves. An empty or failed shelf holds a `ListeningShelf`: a storage box with the message and one button. A loading shelf holds blank sleeves.
- Offer the next step as a button when there is one.

## Keyboard

A full-page text field must not resize its page. Set `resizeToAvoidBottomInset: false`, add `viewInsets.bottom` to the scroll padding, and use `maintainBottomViewPadding: true` on bottom bars. Otherwise the page, and the one under it, move while the keyboard closes.

For a centered form, use `AuroraBackground(avoidKeyboard: true)` instead of scroll padding: the form moves up and the backdrop stays still.

## Backgrounds and transitions

- Page scaffolds use `followTokens.background`, never `Colors.transparent`.
- Page transitions blend over that same color (set in `AppTheme`). Bottom tabs switch without a fade, because half-transparent glass looks washed out.
- `WindowBackground` keeps the native Android window in the app's color. If `background` changes, also update `res/values/colors.xml` and `res/values-night/colors.xml`.

## Player

- Below the playback buttons, `LyricsPeek` shows the line being sung and the next one; tapping it opens the full lyrics. Without timed lyrics it is a plain label.
- Lyrics replace the full control deck with the mini player bar. Tapping the bar brings the full controls back.
- The `Tonearm` lies on the record while it plays and swings off when paused. The small record in page headers (`NowPlayingRing`) turns while it plays.
- On phones the queue is a sheet over the player (`showPlayQueue`), not a page of its own. The record glides to its place above the songs and back; both draw it with `RecordDisc` and share its turns, so it never jumps. Pulling the sheet down moves everything with the finger. The pivot of the `Tonearm` stays where it is on the player; the arm keeps its length and only turns, until the needle lies on the part of the record above the sheet. The ring of the covers runs through the pivot, and `recordRingRadii` spaces the others around it.
- The top-left button always closes the player. System back steps out of lyrics, the queue or the gallery first.

## Gestures

Every release decision goes through `shouldCommitDrag` (`lib/shared/gestures/drag_commit.dart`). It projects the release velocity, ignores micro-flicks, and cancels when the user flicks back.

| Player gesture | Threshold |
| --- | --- |
| Record up/down (next/previous) | 30% of the record page |
| Record left/right, lyrics back | 56 px |
| Pull down the player to close it | 16% of screen height |
| Pull down the queue to close it | 88 px |
| Open / close the playlist gallery | 88 px / 64 px |

A cancelled drag must animate back, and dragging past the end of the queue must meet resistance.
