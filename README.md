<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/icon-dark.png">
    <img src="Docs/Images/icon-light.png" width="140" alt="Linnet's icon: a bird in front of a blue sky">
  </picture>
  <h1>Linnet</h1>
  <p><strong>Your birding outings, photos and life list, together in one Mac app</strong></p>
  <p>
    <img src="https://img.shields.io/badge/release-coming%20soon-2f6fe0?style=flat-square" alt="First release coming soon">
    <img src="https://img.shields.io/badge/macOS-26%2B-59636e?style=flat-square&logo=apple&logoColor=white" alt="macOS 26 or later">
    <a href="LICENSE"><img src="https://img.shields.io/badge/code-MIT-59636e?style=flat-square" alt="Code under the MIT licence"></a>
  </p>
  <p><b>English</b> · <a href="Docs/README.ja.md">日本語</a> · <a href="Docs/README.zh-CN.md">简体中文</a></p>
  <p><b>The installer is coming soon.</b> Choose <b>Watch › Custom › Releases</b> at the top of this page to be told.</p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/en/home-dark.webp">
    <img src="Docs/Images/en/home-light.webp" alt="Home: the year's best photos, what to do next, and the latest species in the life list" width="860">
  </picture>
  <p><a href="#features">Features</a> · <a href="#install">Install</a> · <a href="#your-photos-stay-yours">Privacy</a> · <a href="#questions">Questions</a> · <a href="#for-developers">For developers</a> · <a href="#credits-and-licence">Credits</a></p>
</div>

You come home with a checklist in eBird and a card full of RAW files. Linnet puts the two together. Photos go to the outing they were taken on, the birds in them are identified on your Mac, and the ones you keep become a life list illustrated with your own pictures.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/en/flow-dark.svg">
    <img src="Docs/Images/en/flow-light.svg" alt="From the card to the life list: import, identify, select, edit in Lightroom, life list" width="860">
  </picture>
</p>

## Features

### Every checklist is an outing

Import the data file eBird sends you, and each checklist becomes an outing with its place, time and species. Photos join it by the time they were taken. A day without a checklist can become an outing too, made from its photos.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/en/outing-dark.webp">
    <img src="Docs/Images/en/outing-light.webp" alt="An outing: its place, time and progress, and the species photographed" width="860">
  </picture>
</p>

### The bird gets a name, and you have the last word

A model that knows over 10,000 species runs on your Mac. It weighs its guesses against the birds recorded in that country and shows them next to your checklist for the day. Press a number key to confirm.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/en/identify-dark.webp">
    <img src="Docs/Images/en/identify-light.webp" alt="Identifying a kingfisher: suggestions on the right, the day's checklist below them" width="860">
  </picture>
</p>

### Pick the keepers, then carry on in Lightroom

Shots from one burst stay together, and you go through them from the keyboard: stars, pick, reject. For RAW files this is written to an .xmp file next to the photo, where Lightroom reads it. Linnet suggests a rating too, but writes nothing until you accept it.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/en/select-dark.webp">
    <img src="Docs/Images/en/select-light.webp" alt="Selecting from a burst of four photos of a sanderling" width="860">
  </picture>
</p>

### A life list made of your own photos

Export from Lightroom as usual, and Linnet reads the export folder. Every species gets a page with your photos, your sightings and its IUCN status. Species are numbered in the order you first saw them, as in your eBird Life List.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/en/species-dark.webp">
    <img src="Docs/Images/en/species-light.webp" alt="The life list: photographed species with number and date" width="860">
  </picture>
</p>

### More

<table>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/en/bird-dark.webp">
        <img src="Docs/Images/en/bird-light.webp" alt="A species page">
      </picture>
      <b>Species pages</b><br>Photos, sightings, classification and conservation status in one place.
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/en/photos-dark.webp">
        <img src="Docs/Images/en/photos-light.webp" alt="The photo wall">
      </picture>
      <b>Photo wall</b><br>Finished photos by outing. Search them by bird, place or date.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/en/statistics-dark.webp">
        <img src="Docs/Images/en/statistics-light.webp" alt="Statistics">
      </picture>
      <b>Statistics</b><br>How the life list grows, by year, region and family.
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/en/calendar-dark.webp">
        <img src="Docs/Images/en/calendar-light.webp" alt="Outings on a calendar">
      </picture>
      <b>List, calendar or map</b><br>Three ways to look through your outings.
    </td>
  </tr>
</table>

- **The camera's clock was wrong?** Correct the time once for each camera, and all its photos follow. For RAW files the new time goes into the .xmp.
- **Several people** can share a library, each with their own records.
- **Three languages.** The interface comes in English, Japanese and Simplified Chinese, and bird names can be shown in a language of their own.

## Install

The first installer is being finished and will appear under [Releases](https://github.com/hisashichin/Linnet/releases). Choose **Watch › Custom › Releases** at the top of this page and GitHub will tell you. Linnet will need macOS 26 or later.

If you have Xcode, you can already [build it yourself](Docs/BUILDING.md).

> [!NOTE]
> - Linnet has not been released yet. So far it has only been used on one Mac, with Apple silicon and macOS 27.2.
> - The bird model and eBird's data are for non-commercial use only.
> - Linnet's own backup covers its library. Back up your RAW files and exported photos separately.

## Your photos stay yours

- **Originals are left alone.** Linnet never rewrites a photo you took; it only writes the .xmp next to a RAW file. Files change place only when you add photos and choose Move. From another disk they are copied and checked before the source goes to the Trash.
- **Everything is on your Mac.** There is no account and no server, and your photos are never uploaded.
- **It goes online for four things:** species names and regional lists, conservation status, Apple's maps, and new versions of the app.

## Questions

<details>
<summary><b>Do I need an eBird account?</b></summary>
<br>

Linnet is built around eBird checklists, and that is where it works best. Without them you can still make outings from your photos, identify the birds and select. A species then joins your life list once you have a finished photo of it.
</details>

<details>
<summary><b>Do I need Lightroom?</b></summary>
<br>

No. Linnet reads finished photos from a folder, whichever app put them there: JPEG, TIFF, PNG, JPEG XL, AVIF or HEIC. Stars and flags use standard .xmp files. This has been tested with Lightroom 9.6, not yet with Lightroom Classic or Capture One.
</details>

<details>
<summary><b>Which cameras work?</b></summary>
<br>

Those whose RAW files macOS can open, among them Canon, Nikon, Sony, Fujifilm, OM System, Panasonic and Pentax. JPEG and HEIF straight from a camera or phone work too; their stars and flags stay in Linnet, because no .xmp is written for them.
</details>

<details>
<summary><b>Can I move to another Mac?</b></summary>
<br>

Yes. Make a full backup in Settings › Library, restore it on the other Mac, copy your photo folders over and choose them again in Settings.
</details>

Something else, or something wrong? [Open an issue](https://github.com/hisashichin/Linnet/issues/new/choose) in English, Japanese or Chinese.

## For developers

Swift and SwiftUI, SQLite, Core ML and Metal. [Sparkle](https://sparkle-project.org), for updates, is the only dependency.

[Build it yourself](Docs/BUILDING.md) · [Architecture](Docs/ARCHITECTURE.md) · [Contributing](.github/CONTRIBUTING.md) · [Changes](CHANGELOG.md)

In Chinese: [Data model](Docs/DATA_MODEL.md) · [Design guide](Docs/UI_DESIGN_SYSTEM.md) · [Map data](Docs/MAP_DATA.md)

## Credits and licence

The code is under the [MIT License](LICENSE); the app icon is not included. Linnet builds on the work of others, each under its own terms:

| What | From | Licence |
|---|---|---|
| Species names and taxonomy | [eBird](https://ebird.org), Cornell Lab of Ornithology | eBird terms, non-commercial |
| Birds recorded in each country | [eBird Observation Dataset](https://doi.org/10.15468/aomfnb), Cornell Lab of Ornithology, through GBIF | CC BY 4.0 |
| Conservation status | IUCN Red List, through [AviList v2026](https://www.avilist.org) | CC BY 4.0 |
| Bird identification | [BirdTrace](https://huggingface.co/warden123/BirdTrace-FastViT-MA36-10K) by warden123, converted to Core ML | CC BY-NC 4.0 |
| Borders | [Natural Earth](https://www.naturalearthdata.com) | Public domain |
| Icons | [Lucide](https://lucide.dev) | ISC |
| Updates | [Sparkle](https://sparkle-project.org) | MIT |

The records in the screenshots are made up. The photos are CC0 or public-domain works from Wikimedia Commons, [credited here](Docs/SCREENSHOTS.md).

Linnet is not affiliated with eBird, the Cornell Lab of Ornithology, IUCN or Adobe. A linnet is a small finch with a crimson breast.
