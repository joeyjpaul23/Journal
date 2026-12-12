# Journal

A small native Mac journal. Typewriter font (Courier Prime), white page, Finder-style folders.

**Build:** `./build.sh` (creates `build/Journal.app`), or `./build.sh --install` (also copies it to /Applications).

Entries are `.rtf` files in `~/Documents/Journal`. The folders there are real folders, so you can also open
entries in TextEdit, back them up, or sync them like any other files.

| Shortcut | Action |
|---|---|
| ⌘N / ⇧⌘N | New entry / new folder |
| ⌘T | Today's entry |
| ⌘K | Calendar & writing streak (← → to change month) |
| ⌘B ⌘I ⌘U ⇧⌘X | Bold, italic, underline, strikethrough |
| ⌘1 ⌘2 ⌘3 | Small, medium, large text |
| ⇧⌘F | Focus mode |
| ⇧⌘P | Add photos (or drag / paste them onto the page) |
| ⌃⌘L | Lock |
| ⌘F (in an entry) | Find in the entry |
| ⌘⌫ | Move the selected item to the Trash |

Photos sit in a right-hand column; drag the thin margin line to change the split, drag a photo to move it,
right-click it to remove it. Each entry's photos are kept in a hidden folder beside it
(`.Entry 008 · Dec 12, 2026.photos/`). Renaming, moving and trashing in the app carries them along;
if you rename an entry in Finder, rename that hidden folder too.
