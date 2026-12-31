# Architecture

English · [简体中文](ARCHITECTURE.zh-CN.md)

There are two layers: `LinnetCore`, a Swift package with the data and the logic, and `LinnetApp`, the interface in SwiftUI and AppKit. The app depends on the core. The core imports neither SwiftUI nor AppKit and has no third-party dependencies, only system frameworks such as Foundation, SQLite, ImageIO, CryptoKit, Core ML and Vision. The app adds one dependency, Sparkle, to update itself.

The app was called Nature Atlas Studio at first. Its bundle identifier and the folder of its library still carry that name, so that libraries and keys stay where they are.

```text
SwiftUI pages (Features/<page>)
  → AppModel (@MainActor, split by subject into AppModel+*.swift), OutingsModel (state of the outings page)
    → LibraryWorkspace actor (opens and switches libraries; keeps the old one if that fails)
      → LibraryStore actor (split by function into LibraryStore+*.swift) → Repositories → SQLiteConnection → the system's sqlite3
  → files outside the library: originals (read only, stars in .xmp), the folder of finished photos, the identification cache
```

## Modules of the core

| Folder | What it does |
|---|---|
| `Database/` | `SQLiteConnection`, `SchemaMigrator` (step-by-step migrations; the schema is in [Data model](DATA_MODEL.md)), one `*Schema.swift` for each version |
| `Library/` | The `LibraryStore` actor and its extensions: imports, life list, identifications, statistics, decisions on originals, folders of finished photos, taxonomy; `LibraryWorkspace` switches libraries; `LibraryLayout` knows the folders and the manifest |
| `Repositories/`, `Models/` | Field mappings defined in source only (the interface cannot pass SQL); value types for records, filters and overviews |
| `Imports/` | Reading CSV, adapters for eBird and iNaturalist, previews and comparison |
| `Outings/` | Outings from eBird checklists; scanning originals and caching what was read; copying originals; stars, flags and times in .xmp |
| `BirdID/` | Core ML identification with BirdTrace, ranking candidates by regional lists, the quality score behind automatic ratings, focus points of Nikon Z, Sony, Canon and Fujifilm files (raw, and JPEG straight from the camera) |
| `Taxonomy/` | Snapshots of the eBird taxonomy with fixed checksums, parsing its API, the IUCN Red List |
| `LifeDex/` | The evidence behind the life list |
| `Photos/` | Checking JPEGs, names, safe writing of managed files |
| `Backup/` | Full backup, verification, restoring into a new folder; file operations by directory descriptor in `SafeLibraryFiles` |

## Structure of the app

- `App/`: `LinnetApp` (entry), `AppModel` and its extensions, `AtlasCommands` (menus and shortcuts), `EBirdKeychain` (the eBird key is kept in the keychain only), `IUCNSync`, `RedListUpdates`, `EBirdReleaseWatch`, `L10n`, `LibraryPreferences`.
- `Features/<page>/`: Opening (animation, drawn with Metal), Setup, Dashboard, Outings (with the identification desk and the maps), Species (life list and species pages), Photos (wall, viewer, inspector), Statistics, Review (the year in review and its pictures), Add (adding photos and checklists, and what is asked about them) with Organize (the pages behind it), Import (reading eBird files and name mapping), Settings, Update (only `SparkleUpdates.swift` touches Sparkle), Navigation (sidebar and root view), Shared (the design system `AtlasStyle` and common controls).
- Pages only read originals and records. Everything written goes through AppModel to the core.
- Preferences such as sorting and folders are in UserDefaults. They belong to the Mac and not to the library.

Two names differ between the code and the interface: the Add page is `Inbox` in types and navigation, and types of the life list are called `LifeDex`.

## Keeping data safe

- **Transactions.** Foreign keys, WAL and full sync are on. Each migration, import or batch edit is one transaction and rolls back as a whole. A library from a newer version of the app is refused.
- **Concurrent edits.** Records carry a `revision` that is checked on update, so a stale edit cannot overwrite a newer one.
- **CSV.** Only regular files are read, symbolic links are refused, and size and modification time are compared before and after. Limits: 50 MB, 100,000 rows, 256 columns, 1 MB for a field. A preview is read only; before writing it is compared again under the write lock, and a change asks for a new preview.
- **Photos.** Files written to the library are staged first, checked by length and SHA-256, decoded completely, and then published without overwriting. The database stores relative paths only.
- **Originals.** RAW files and EXIF are never rewritten; stars, flags and corrected times go into the .xmp beside them. Files move only when photos are added with Move, and the source goes after the copy has been checked.
- **Updates.** The feed and the installer are signed with EdDSA, and the app refuses either if the signature does not match. An update replaces the app and leaves the library alone.
- **Backups.** They use SQLite's online backup, so committed WAL content is included. Every file is listed with its SHA-256. A backup is restored into a new folder and never over an existing library. Backups are not encrypted.
