<p align="center"><img src="docs/ZipMan.svg" width="160" alt="ZipMan icon"></p>

# ZipMan

An archive manager for macOS built on the [7-Zip](https://www.7-zip.org/) engine. Open archives without extracting them, browse and edit their contents, and do everything from the Finder right-click menu.

> **Beta.** Try it on archives you have a copy of first.

## Features

- **Browse without extracting:** open archives in a window, walk through folders, open archives inside archives.
- **Finder menu:** Open Archive, Extract Here, Extract to a folder, Test Archive, Add to Archive, Compress to 7z or zip, checksums.
- **Create:** 7z, zip, tar, tar.gz and tar.xz, with compression levels. 7z and zip also support passwords (AES-256) and split volumes; 7z can encrypt file names.
- **Edit:** add, delete and rename files inside 7z, zip, tar and compressed tar archives. Edit a file from an archive and ZipMan offers to update it. Every change is made on a copy, tested and compared before it replaces the original.
- **Read:** formats supported by 7-Zip, such as RAR, ISO, CAB, DMG, WIM, MSI and many EXE files. These are read-only.
- **Checksums:** CRC-32, CRC-64, XXH64, MD5, SHA-1, SHA-256, SHA-384, SHA-512, SHA3-256 and BLAKE2sp, with a field to compare against a published value.

## Requirements

- macOS 13 or later
- Apple silicon (M1 or later). Intel Macs are not supported.

## Install

1. Download the `.dmg` from the Releases page, open it and drag **ZipMan** to **Applications**. The disk image also contains these steps in `Read Me First.txt`.
2. Open ZipMan. ZipMan is not notarized by Apple, so macOS blocks it the first time. Choose **Done** (not Move to Trash).
3. Go to **System Settings ▸ Privacy & Security**, scroll down to the message about ZipMan and click **Open Anyway**. Do this only if you downloaded ZipMan from this repository and trust it.
4. ZipMan offers to open the extension settings. Turn on **ZipMan** there to get the Finder menu. In macOS 15 it is under **General ▸ Login Items & Extensions ▸ File Providers**; in macOS 13 and 14 look under **Privacy & Security ▸ Extensions**.

macOS asks for permission the first time ZipMan opens a file in Downloads, Desktop or Documents.

### Verify the download

```bash
shasum -a 256 ~/Downloads/ZipMan-*.dmg
```

Compare the result with the SHA-256 on the release page.

## Updates

When a new version is found, ZipMan asks before downloading it. The download is saved only if its SHA-256 matches the published one, and it is marked as quarantined, like a download from a browser. You install it yourself: quit ZipMan, open the disk image and drag ZipMan to Applications. If macOS blocks the new version, repeat step 3 of Install.

## Build from source

Needs the Xcode Command Line Tools; Xcode is not required.

```bash
./test.sh      # engine tests
./install.sh   # builds, installs to /Applications and enables the Finder menu
```

If a code signing certificate named `ZipMan Local` is in your keychain it is used, so macOS keeps permissions between builds. Otherwise the app is signed ad hoc.

## Limitations

- RAR, ISO, DMG, split and self-extracting archives cannot be edited.
- ZIP passwords are limited to ASCII characters.
- Extraction stops on a damaged archive; partially recovered files are not kept.
- The checksum shown for an `.app` is a fingerprint of its contents, specific to ZipMan. It does not match the hash of a download.

## Privacy

ZipMan has no analytics. Its only network connection is to GitHub, to check for updates: at most once a day automatically, and when you choose **Check for Updates…**. Nothing about you or your files is sent, but GitHub sees your IP address, as with any connection. To turn the daily check off, clear **ZipMan ▸ Check for Updates Automatically**. Passwords are passed to the engine through a pipe, never on the command line, and are not stored.

## License

ZipMan is licensed under the [Apache License 2.0](LICENSE). The bundled 7-Zip engine has its own licenses (LGPL, unRAR restriction, BSD); see [NOTICE](NOTICE) and [7zip-License.txt](vendor/7zip-License.txt). ZipMan is not affiliated with 7-Zip.
