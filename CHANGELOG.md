# Changelog

## 1.2

_2026-12-30_

PhotoSort 1.2 makes swapped faces fit much better and only suggests faces of the same person.

### New Features

- Choose what is swapped: the whole face or only the eyes, separately for each person. With “Eyes Only”, the mouth and chin stay as they are in the photo.
- Recognize the same person when swapping faces. PhotoSort now compares the faces themselves instead of only their position and hair, and leaves out everyone else. If it is not quite sure, it says so. The model it uses is included in the app and runs on your Mac.

### Improvements

- Swapped faces now adapt to the photo: PhotoSort compensates for a head that is turned or tilted a little differently and matches light, sharpness and noise.
- When you save a swapped face at full resolution, PhotoSort uses exactly the face you picked.

### Fixes

- Decisions you make while new photos are still being synced in the background are no longer lost.
- Photos you edited in the Photos app, Immich or PhotoPrism get a new preview and a new rating.
- The protected text in file names now applies while you type, without pressing Return.
- Folders named “Aussortiert” or “Rejected” are now skipped at every level, so rejected photos do not come back when you add a parent folder.

### Good to Know

- PhotoSort may miss a matching face, for example when the head is turned far to the side.
- If the head is turned far to the side, the nose can look slightly bent after the swap. Look closely or pick a different face.
- The app is about 10 MB larger because it includes the face model [SFace](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface) (Apache 2.0).

[All changes since 1.1](https://github.com/JonasTae/PhotoSort/compare/v1.1...v1.2)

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
