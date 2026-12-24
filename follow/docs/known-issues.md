# Client issues found during the December 2026 UI pass

## Fixed

| Area | Problem | Cause |
| --- | --- | --- |
| Search | Layout squeezed by the keyboard, jitter when going back | The page and the shell beneath it both resized with the keyboard, and bottom bars lost their safe-area padding |
| Search | Double border around the search field | Theme borders were drawn inside the glass panel |
| Settings | Server address was read-only | No action was wired up; it now shares the login dialog |
| Server switch | Account pages could rebuild while the API client was locked | Local state was cleared during the switch instead of before it |
| Player | Short flicks changed track; longer drags snapped back | 16 px was enough for a flick, direction was ignored, and the return had no animation |
| Player | Playlist pull-down sometimes ignored | Only a 48 px strip reacted, and starting just below it closed the player instead |
| Player | Playlist panel hard to push closed | The opening threshold was reused, so closing needed about 250 px |
| Player | Pull-down hint hidden behind the tonearm | Both were centered |
| Player | Quality selector showed "Original" before playback started | It ignored the saved preference |
| Android | Release builds were signed with the debug key when no keystore was configured | The missing-key check had been removed; such builds now stop with an error |
| Player | Closing from lyrics went back to the record first | The button used the same path as system back |
| Downloads | The empty Downloaded page sat at the top | A nested scroll view gave the state view no height to center in |
| Page transitions | Pages lightened while switching in dark mode | They blended over `colorScheme.surface`, which is lighter than the page background |
| Android | The window could flash white behind a dark app | Its color followed the system theme instead of the app theme |
| Settings | A failed cache cleanup was reported as done | The error was swallowed |

## Open

1. **Screen-reader text is Chinese only.** The record gestures (`player_cover_art.dart`) and empty-state illustrations (`app_state_view.dart`, `playlist_gallery_drawer.dart`) bypass `AppLocalizations`.
2. **Player drags rebuild the whole page.** Each pointer move calls `setState` on `PlayerPage`, including its blur layers. Profile on a low-end phone; moving the offsets into `ValueNotifier`s would isolate the work.
3. **Privacy, terms and support rows only copy the link.** They look like navigation rows but do not open anything.
4. **Remaining style differences.** The session list and play queue sheets draw their own headers, and the downloads page and track tile still branch on `isDark` for some surfaces.
