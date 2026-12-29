# Contributing

Thank you for looking into Linnet. You can write in English, Japanese or Chinese.

**日本語や中国語でもかまいません。** / **可以用中文或日文。**

## Reports and ideas

[Open an issue](https://github.com/hisashichin/Linnet/issues/new/choose). For something that went wrong, the version of Linnet (Settings › About), the version of macOS and the steps that led there help most. Please check screenshots and files for names, places and coordinates you would rather keep to yourself.

## Changes to the code

Linnet is developed in a private repository, and this one is exported from it with each release. A pull request is therefore not merged here: if it fits, it is applied by hand, with credit to you, and appears with the next version. For anything larger than a fix, please open an issue first.

- [Building Linnet](../Docs/BUILDING.md) and [Architecture](../Docs/ARCHITECTURE.md) are the places to start.
- Run `bash Scripts/verify.sh` before you send a change.
- After adding or removing Swift files or resources, run `python3 -I Scripts/generate_project.py`.
- Text in the interface is written in Chinese in the code, with its English and Japanese in `Sources/LinnetApp/Resources/Translations.json`; a test finds what is missing.
- Use made-up names, places and coordinates in tests and examples.

By submitting a code contribution, you agree to license it under the [GNU General Public License, version 3 or any later version](../LICENSE) (GPL-3.0-or-later). Please identify any third-party material and its licence separately.
