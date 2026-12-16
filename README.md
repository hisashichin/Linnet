<p align="center"><img src="Docs/Images/icon.png" width="128" alt="Linnet"></p>
<h1 align="center">Linnet</h1>
<p align="center"><b>Your birding records and photos, together, outing by outing</b></p>
<p align="center"><b>English</b> · <a href="README.ja.md">日本語</a> · <a href="README.zh-CN.md">简体中文</a></p>
<p align="center"><a href="https://github.com/hisashichin/Linnet/releases/latest"><img src="Docs/Images/download-en.svg" height="44" alt="Download for Mac"></a></p>
<p align="center"><sub>Free · macOS 26 or later · The interface is in Simplified Chinese for now</sub></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/home-dark.jpg">
    <img src="Docs/Images/home-light.jpg" alt="Home: the year's best photos, what to do next, and the latest species in the life list" width="860">
  </picture>
</p>

You come home with a checklist in eBird and a card full of RAW files. Linnet puts the two together. Photos go to the outing they were taken on, the birds in them are identified on your Mac, and the ones you keep become a life list illustrated with your own pictures.

## Every checklist is an outing

Import the data file eBird sends you, and each checklist becomes an outing with its place, time and species. Photos join it by the time they were taken.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/outing-dark.jpg">
    <img src="Docs/Images/outing-light.jpg" alt="Every checklist is an outing" width="860">
  </picture>
</p>

## The bird gets a name, and you have the last word

A model that knows over 10,000 species runs on your Mac. It weighs its guesses against eBird's list for the region and shows them next to your checklist for the day. Press a number key to confirm.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/identify-dark.jpg">
    <img src="Docs/Images/identify-light.jpg" alt="The bird gets a name, and you have the last word" width="860">
  </picture>
</p>

## Pick the keepers, then carry on in Lightroom

Bursts stay together, so you can rate, keep or reject them side by side. Stars and flags go into an .xmp file next to the RAW, where Lightroom reads them. Linnet suggests a rating too, but writes nothing until you accept it.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/select-dark.jpg">
    <img src="Docs/Images/select-light.jpg" alt="Pick the keepers, then carry on in Lightroom" width="860">
  </picture>
</p>

## A life list made of your own photos

Export from Lightroom as usual. Linnet reads the export folder and gives every species a page with your photos, your sightings and its IUCN status. Each one keeps its number for good.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/species-dark.jpg">
    <img src="Docs/Images/species-light.jpg" alt="A life list made of your own photos" width="860">
  </picture>
</p>

There is also a photo wall you can search by bird, place or date, and statistics by region and family. Several people can share a library, each with their own records. Species names can be shown in Chinese, Japanese or English.

## Your photos stay yours

- **Originals are left alone.** Linnet never moves, renames or rewrites a RAW file. It only writes the .xmp next to it.
- **Everything is on your Mac.** There is no account and no server, and your photos are never uploaded.
- **It goes online for four things:** species names and regional lists, conservation status, Apple's maps, and new versions of the app.

## Install

1. Download the DMG from the [latest release](https://github.com/hisashichin/Linnet/releases/latest) and drag Linnet to Applications.
2. The first time, macOS will stop it, because the app is not notarised by Apple. Open **System Settings › Privacy & Security** and click **Open Anyway**.
3. Follow the setup and import your first eBird checklists.

When a new version is out, an icon appears at the bottom left. You decide when to install it.

> [!NOTE]
> **Good to know first**
>
> - Japanese and English interfaces are planned but not ready.
> - So far it has only been used on one Mac, with Apple silicon and macOS 27.2.
> - The bird model and eBird's data are for non-commercial use only.
> - Linnet's own backup covers its library. Back up your RAW files and exported photos separately.

## For developers

Swift and SwiftUI, SQLite, Core ML and Metal. [Sparkle](https://sparkle-project.org), for updates, is the only dependency.

[Build it yourself](Docs/BUILDING.md)

In Chinese: [Architecture](Docs/ARCHITECTURE.md) · [Data model](Docs/DATA_MODEL.md) · [Design guide](Docs/UI_DESIGN_SYSTEM.md) · [Changes](CHANGELOG.md)

## Credits and licence

The code is under the [MIT License](LICENSE); the app icon is not included. Linnet builds on the work of others, each under its own terms:

| What | From | Licence |
|---|---|---|
| Species names and taxonomy | [eBird](https://ebird.org), Cornell Lab of Ornithology | eBird terms, non-commercial |
| Conservation status | IUCN Red List, through [AviList v2026](https://www.avilist.org) | CC BY 4.0 |
| Bird identification | [BirdTrace](https://huggingface.co/warden123/BirdTrace-FastViT-MA36-10K) by warden123, converted to Core ML | CC BY-NC 4.0 |
| Borders | [Natural Earth](https://www.naturalearthdata.com) | Public domain |
| Icons | [Lucide](https://lucide.dev) | ISC |
| Updates | [Sparkle](https://sparkle-project.org) | MIT |

The records in the screenshots are made up. The photos are CC0 or public-domain works from Wikimedia Commons, [credited here](Docs/SCREENSHOTS.md).

Linnet is not affiliated with eBird, the Cornell Lab of Ornithology, IUCN or Adobe. A linnet is a small finch with a crimson breast.
