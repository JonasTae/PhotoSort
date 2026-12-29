# PhotoSort

[Deutsch](manual.de.md)

A Mac app that compares similar photos and helps you keep the best ones from every series. The photos come from the
Photos app, from folders, from an iPhone or from your own photo server. **Everything runs on your Mac.**
The rating uses the image recognition built into macOS, and your photos are never uploaded anywhere.

## Installing

PhotoSort needs macOS 26 or later and a Mac with Apple silicon (M1 or newer). Download the DMG from the
[Releases](https://github.com/JonasTae/PhotoSort/releases) page, open it and drag **PhotoSort** into your
Applications folder.

The first time you open it, macOS asks whether you really want to open an app from the internet. Click **Open**.

## Language

PhotoSort follows the language of your Mac. It speaks German and English, and English is used for every other language.
You can pick a language yourself under **Settings**, **General**.

## Photo sources

The sidebar only shows your own sources. Add more with **Add Source** at the bottom left.
You can also drag a folder from the Finder into the window or onto the Dock icon. To try things out, open the album with
drawn photos under **Help**, **Open Sample Album**.
Right-click a source to **refresh** or **remove** it. When you remove a source, PhotoSort deletes everything it loaded from there. Your photos stay, and your selection returns when you add the source again. Each login form tells you where to find the details.

- **Immich**: enter the address (such as `http://192.168.178.50:2283`) and an API key. Create the key in Immich under your
  profile picture, **Account Settings**, **API Keys**. Required permissions: `album.read`, `asset.read`,
  `asset.view`, `albumAsset.delete`, `albumAsset.create`. To rotate originals (Immich 2.5 or later), also
  `asset.edit.get`, `asset.edit.create`, `asset.edit.delete`, and to save photos with open eyes `asset.download`
  and `asset.upload`. A login is only saved if it works.
  If macOS asks whether PhotoSort may access devices on your local network, allow it.
- **Photos app**: click **Allow Access to Photos** and confirm the dialog. Images that are only in iCloud are
  loaded when you open an album. If you declined, turn access on in System Settings under
  **Privacy & Security**, **Photos**.
- **Folders**: add them with **+** or drag them in, with subfolders if you like. Every folder appears like an album. Hidden
  folders and the libraries of other apps are skipped. This also works with iCloud Drive, Google Drive, Dropbox and
  OneDrive if they appear in the Finder, and with network drives. Files that are only online are loaded when you open the folder.
- **Synology** and **QNAP**: connect the photo folder in the Finder with **Go**, **Connect to Server**, then add it.
  Albums from Synology Photos and QuMagie do not appear, only folders.
- **iPhone and camera**: connect with a cable, unlock and tap “Trust”. Every month appears like an album.
- **Lightroom and digiKam**: opens a folder that is also used there and marks rejected photos as rejected.
- **PhotoPrism** (April 2024 or later): address and an app password with “Full Access”.
- **Nextcloud** (25 or later, with the “Photos” app): enter the address and log in with your browser.
- **Piwigo** (14 or later): address, user name and password. Only administrators may remove photos from albums.
- **LibrePhotos**: address, user name and password. Only the login is stored, not the password.
- **Lychee** (7.1 or later): address and API token from your profile.

Apart from Immich, the servers have only been tested against simulated servers so far, and the iPhone only with a
simulated device. Try them with a test album first.

## How it works

- **Series**: photos that were taken shortly after each other and look alike form a series. The bar at the top has one line for
  each: green is done, gray is open, the tall one is the current series. Point at a line for a preview, click it to jump there.
- **Comparing**: the photos are shown side by side, sorted by points and never cropped. A click switches between
  “Keep” (green frame) and “Rejected”. **Done, Next** confirms the series.
- **Faces**: point at a face to see it large. The arrow button opens the whole photo, where a click zooms in.
- **Zooming together**: spread two fingers on the trackpad, or right-click a spot and choose **Zoom All Photos In Here**. All
  photos of the series then show the same spot, and on faces the same person. Drag to move them, press Esc to see them in full
  again. The spot also stays when you step through the large photos. You can turn this off under **Settings**, **General**.
- **Points**: smile, open eyes, sharpness, well captured faces and exposure, each from 0 to 100. The best value in the
  series is blue. This is only a suggestion, and you can change how much each quality counts in Settings.
- **Deciding without a suggestion**: under **Settings**, **Rating** you can hide the suggestion and the points. The photos are
  then shown in the order they were taken, and whatever you do not reject is kept.
- **Copies**, such as smaller ones from WhatsApp, are recognized and marked to be rejected.
- **Protected photos** are always kept and have a thick light orange frame. You choose them with a text in the file name,
  for example your last name, under **Settings**, **Rejected Photos**. Series that only contain such photos are not shown.
- **Favorites** from the Photos app and from Immich are protected in the same way. Right before anything is removed, PhotoSort
  checks once more whether you added a heart. You can turn this off under **Settings**, **Rejected Photos**.
- **Albums you have opened before** are back immediately. Changes made in the meantime are picked up in the background.
- **Large albums** take a while the first time. The Dock icon shows the progress, and you get a notification if the album is
  ready while you are somewhere else.
- **New photos in a finished album**: when you open an album again that you have already gone through, you go straight to the
  series with new photos. What you decided earlier is purple instead of green. Press ← or click the bar to go back there and
  change your selection.
- **Removed photos** stay in their series, faded. Click one to select it, and **Bring Back** at the top right puts all
  selected photos back into the album. Single removed photos are in the overview under “Single Photos”.
- **Single photos** can be shown and hidden with **Single Photos** in the toolbar or with the E key.
- **Back to where you were**: “Done, Next” skips finished series. ⌫ takes you back to where you were before the jump, also
  after a click in the bar or the overview. Your selection stays confirmed. ← always goes back exactly one series.
- **Undo** works step by step with ⌘Z until you open another album. The i button shows all keyboard shortcuts.

## Swapping faces

Right-click a photo and choose **Swap Faces**. For every person, PhotoSort shows their faces from the other photos of the
series, including photos you have already removed. The best ones come first, but you can pick any of them, even one with closed
eyes or one that PhotoSort ranks lower. If someone has their eyes closed, the photo says **Eyes closed? Check**, and a face with
open eyes is already selected. Everything is calculated on your Mac and nothing is made up: every face comes from one of your photos.

On the left you see the whole photo, on the right a close-up of the face in question. Press the **space bar** at any time to
switch between before and after.

If the head is turned or tilted differently in the other photo, PhotoSort compensates for that, and it also matches light,
sharpness and noise. This works well for small differences. If the head is turned far to the side, look closely at the nose, or
pick a different face. **Whole Face** and **Eyes Only** decide what is swapped. PhotoSort suggests one of them, and you can
choose for each person. With **Eyes Only**, the mouth and chin stay as they are in this photo.

**Save as New Photo** puts the picture together from the originals at full resolution and adds it to the album,
with the same capture time. The originals stay as they are. This works with the Photos app, Immich, folders, Synology and QNAP.

## Faces

When you move the pointer over a photo, the recognized faces are outlined, and the one under the pointer is shown large next to it.
PhotoSort also searches enlarged sections so that small faces are not missed. Narrow or laughing eyes only count as closed
if there is good evidence for it.

Under **Settings**, **Rating** you can turn on **Outline faces in color**. Every face in the photo then gets a thin outline:
green means smiling, eyes open and well captured, yellow means eyes open without a smile, red means eyes closed.
People in the background only get their outline when you point at the photo. Faces that you pointed out yourself stay white.

- **Find Another Face** (right-click a face): PhotoSort looks for the same person in the series and on photos up to two
  minutes before and after, and shows all versions by rank. The result is added to the album as a new photo. PhotoSort
  only suggests faces it recognizes as the same person. If it is not quite sure, it says so.
- **Add Face Here** (right-click anywhere else): for faces that were not recognized. PhotoSort immediately looks for it
  on the other photos of the series and shows it next to them. Where it is missing, point it out with a right-click.
- Added frames can be made larger or smaller and removed with a right-click. They do not count towards the points.

## Date ranges

In the **Photos app** and **Immich**, date ranges are listed above the albums: last month, the last 3, 6 and 12 months, and
**Custom Date Range** with two dates. They show all photos from that time, whether or not they are in an album. Hidden and
archived photos are left out. The fixed ranges always end today and move along.
What you have confirmed with “Done” in one date range also counts in the others. Previews that are already there are not
loaded again. Long date ranges can still take a while the first time, especially if the photos are only in iCloud.
Remove your own date ranges from the list with a right-click.

There is no album here to remove photos from, so date ranges have a setting of their own: in the Photos app, rejected photos go
to the trash after you confirm. In Immich they are archived, or moved to the trash or deleted if you prefer.

## Rejected photos

Nothing in the album changes until you click the button at the top right. This only affects photos from series you have
confirmed with “Done”.

By default, all photos are kept:

- **Photos app and photo servers**: the photos only leave the album. They stay in your library. In **Piwigo**,
  photos that are in no other album are listed as “Orphans” afterwards. Do not delete them there.
- **Folders, Synology and QNAP**: the photos go into the subfolder “Rejected”.
  Files that belong to a photo go with it: the RAW file of the same shot, the video of a Live Photo and edits (XMP and AAE).
  This also applies to the trash and to deleting. If it is not certain that a file belongs to a photo, it stays where it is.
- **iPhone and camera**: the photos you keep are copied to a folder on the Mac. Nothing changes on the device.
- **Lightroom and digiKam**: save your edits to the files first. Afterwards bring in the mark with
  “Read Metadata from File”, in digiKam with “Reread Metadata From Files”. HEIC and PNG are not supported.

You decide what the button does for each photo source under **Settings**, **Rejected Photos**. PhotoSort then does not ask
every time, only before moving photos to the trash or deleting them permanently. Instead of the default you can choose:

- **Archive**: Immich and PhotoPrism. The Immich key also needs `asset.update` for this.
- **Move to trash**: Photos app, folders, Synology, QNAP and Immich (`asset.delete`). The photos disappear everywhere,
  not only from the album. If a network drive or your Immich has no trash, everything stays as it is.
- **Delete permanently**: folders, Synology, QNAP and Immich (`asset.delete`). This cannot be undone.

If you turn on **Show how much space is freed**, PhotoSort tells you beforehand. For the Photos app this needs macOS 27.
If a source does not report file sizes, nothing is shown.

Bring back single photos in their series. **Album**, **Bring Back Removed Photos** undoes the whole last removal, and the
ones before it if you repeat it.
PhotoSort can only bring photos back from the trash in Immich. Otherwise you will find them in the trash of your Mac or in the
Photos app under “Recently Deleted”.

Some albums in the Photos app cannot be changed, for example many shared ones. There you can only compare.

## Rotating

The rotate button below a photo turns it immediately, at first only in PhotoSort. **Album**, **Turn Sideways Photos Upright**
shows all photos in which faces lie on their side. **Apply Rotation to Originals** then changes the originals:

- **Immich** stores the rotation as an edit, the original file stays.
- **Photos app**: the rotation applies on all your devices, and “Revert to Original” undoes it. Live Photos can only be rotated there.
- **Folders, Synology, QNAP and PhotoPrism**: for JPEG files, only the orientation tag changes. Other formats
  stay unchanged.

For all other sources, the rotation only applies in PhotoSort.

## Where everything is stored

Settings, selection, previews and backups are in `~/Library/Application Support/PhotoSort`, as readable
files. The passwords and API keys of your servers are in the Mac keychain.

**Settings**, **General** shows how much space this takes. You can also delete the previews there.
Your selection is kept, and PhotoSort loads the images again the next time you open an album. The images of rejected photos
stay so that you can still bring them back later. They are only deleted when you remove the source.

## New versions

PhotoSort does not check on its own. Under **Settings**, **General** you can turn on **Tell me about new versions**. The app
then asks GitHub when it starts, at most once a day, and shows a new version on the start page. To check just once, choose
**Check for a New Version** in the **PhotoSort** menu. You download and install it yourself.

## For developers

Building, testing and the structure of the code are described in [CONTRIBUTING.md](../CONTRIBUTING.md).
