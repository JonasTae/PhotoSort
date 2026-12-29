# Changelog

## 1.1

_2026-12-29_

PhotoSort 1.1 lets you zoom into all photos of a series at once and keeps your favorites safe.

### New Features

- Zoom all photos of a series together. Spread two fingers on the trackpad, or right-click a spot and choose “Zoom All Photos In Here”. Every photo then shows the same spot, and on faces the same person.
- Protect favorites from the Photos app and Immich. Photos with a heart are always kept, and PhotoSort checks for new hearts once more right before it removes anything.
- Decide without a suggestion: hide the suggestion and the points and see the photos in the order they were taken. Off by default, under Settings, Rating.
- Show how much space is freed before photos go to the trash or are deleted. Off by default, under Settings, Rejected Photos. For the Photos app this needs macOS 27.
- Tell you about new versions. Off by default, under Settings, General. If you turn it on, PhotoSort asks GitHub at most once a day. You can also check once from the PhotoSort menu.

### Improvements

- In folders, the files that belong to a rejected photo now go with it and come back with it: the RAW file of the same shot, the video of a Live Photo and edits (XMP and AAE). If it is not certain that a file belongs to a photo, it stays where it is.
- The large view keeps the zoomed spot when you step to the next photo.

### Good to Know

- Two of these change what happens without you turning anything on: favorites are now kept, and accompanying files in folders are moved, trashed or deleted together with their photo. You can turn off the protection of favorites under Settings, Rejected Photos.

[All changes since 1.0](https://github.com/JonasTae/PhotoSort/compare/v1.0...v1.1)

## 1.0

_2026-12-29_

First public version.
