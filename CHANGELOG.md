# Changelog

## [0.8.0](https://github.com/doqhu/addict/compare/v0.7.0...v0.8.0) (2027-01-02)


### Features

* add Spanish, Catalan and Russian interface languages ([#59](https://github.com/doqhu/addict/issues/59)) ([d2c053e](https://github.com/doqhu/addict/commit/d2c053ea1136bc43b51ef99a1c1541287afb300a))


### Bug Fixes

* **macos:** follow the permissions and the compiler of macOS 27.3 ([#62](https://github.com/doqhu/addict/issues/62)) ([7534908](https://github.com/doqhu/addict/commit/7534908808390d30a9aff96d6fe820e4c2aa37bf))


### Performance Improvements

* **macos:** show the lookup panel within 60 ms ([#61](https://github.com/doqhu/addict/issues/61)) ([63b9b7f](https://github.com/doqhu/addict/commit/63b9b7fd3808bc990d3203291b72621f88757a8f))

## [0.7.0](https://github.com/doqhu/addict/compare/v0.6.0...v0.7.0) (2026-12-18)


### Features

* **macos:** add the native Mac app ([#39](https://github.com/doqhu/addict/issues/39)) ([1feacc4](https://github.com/doqhu/addict/commit/1feacc40e9181dd36ec44759a05fdf5e6e798e6f))
* **macos:** fall back to a verified copy when Accessibility gives no selection ([#46](https://github.com/doqhu/addict/issues/46)) ([eaeef4f](https://github.com/doqhu/addict/commit/eaeef4f2cb3169c5ee4cb59e005d472167f754ac))
* **macos:** look up copied text from the Read explainer without Accessibility ([#47](https://github.com/doqhu/addict/issues/47)) ([2322904](https://github.com/doqhu/addict/commit/2322904571aefb73278b3d0aab07b45644cc4f62))
* **macos:** notarized DMG releases and in-app updates with Sparkle ([#54](https://github.com/doqhu/addict/issues/54)) ([f48cbb9](https://github.com/doqhu/addict/commit/f48cbb9b313b8453b8d1d48d2362ca79f1e9b1dc))
* **macos:** read Catalan from a drawn rectangle with a bundled Tesseract ([#52](https://github.com/doqhu/addict/issues/52)) ([5fff7e0](https://github.com/doqhu/addict/commit/5fff7e0a7cef65d21bb9d90d6a88a3be952a4af4))
* **macos:** read Spanish and Russian from a drawn rectangle ([#50](https://github.com/doqhu/addict/issues/50)) ([a6db70b](https://github.com/doqhu/addict/commit/a6db70b369e42fc08f628e9ab4e0c868dd9b8307))
* **macos:** show the Capture explainer instead of a permission failure ([#51](https://github.com/doqhu/addict/issues/51)) ([7440184](https://github.com/doqhu/addict/commit/74401849fc5776368d429eb2d02b5519849b860a))


### Bug Fixes

* **ci:** a flaky build-indexes test and the gnu.org GPL download ([#53](https://github.com/doqhu/addict/issues/53)) ([18c5bb1](https://github.com/doqhu/addict/commit/18c5bb1e4874443c9a371e9c2dcbf86526b39853))
* **ci:** let release-please bump the Flatpak workspace version ([#56](https://github.com/doqhu/addict/issues/56)) ([85c8fc3](https://github.com/doqhu/addict/commit/85c8fc37823821a6fe48403dd86a020fbde1f6ae))
* **macos:** give the lookup panel the Linux window's shapes and sizes ([#55](https://github.com/doqhu/addict/issues/55)) ([e40d3c8](https://github.com/doqhu/addict/commit/e40d3c8d418040ab372c483c137687bd44a7c8ad))
* **macos:** make the more chip an in-line toggle, hide the panel before macOS permission prompts ([#49](https://github.com/doqhu/addict/issues/49)) ([28e052e](https://github.com/doqhu/addict/commit/28e052ee4da75d233d5eee6be3aeb906066f5514))
* **macos:** singular first-run shortcut copy, save the panel's language choice, keep windows above the panel ([#42](https://github.com/doqhu/addict/issues/42)) ([33899c9](https://github.com/doqhu/addict/commit/33899c93c43baec8769104b158a0e0a122348ed7))
* play grouped recordings, restore macOS edit shortcuts, restyle the Commons link ([#48](https://github.com/doqhu/addict/issues/48)) ([6241f2a](https://github.com/doqhu/addict/commit/6241f2a38e5a7529f8634b7d62af41a20504f7e4))
* **release:** unblock the signed Mac candidate and the AppImage inputs ([#41](https://github.com/doqhu/addict/issues/41)) ([7530667](https://github.com/doqhu/addict/commit/75306678a54b382b601b0840b3ee44cbe5e40976))

## [0.6.0](https://github.com/doqhu/addict/compare/v0.5.0...v0.6.0) (2026-11-27)


### Features

* make about credit URLs clickable and fix main menu item contrast ([#38](https://github.com/doqhu/addict/issues/38)) ([3fc3f61](https://github.com/doqhu/addict/commit/3fc3f61744361e38f332dee13dd369d6c70519ee))
* ship the shared controller on Linux ([#37](https://github.com/doqhu/addict/issues/37)) ([448b4ba](https://github.com/doqhu/addict/commit/448b4baaebd764b47e86c1f678e9bcc79759febe))
* translate a sentence read by the shortcut at once ([#34](https://github.com/doqhu/addict/issues/34)) ([9679098](https://github.com/doqhu/addict/commit/967909883b3ff2d4fee01ddae4eeb1f38a714c7e))

## [0.5.0](https://github.com/doqhu/addict/compare/v0.4.1...v0.5.0) (2026-11-20)


### Features

* add offline Russian dictionary articles ([#32](https://github.com/doqhu/addict/issues/32)) ([e47dbc6](https://github.com/doqhu/addict/commit/e47dbc669f05150d97801ca6c7c9dd441f872669))

## [0.4.1](https://github.com/doqhu/addict/compare/v0.4.0...v0.4.1) (2026-11-19)


### Bug Fixes

* **appimage:** pin libaom 3.15.3, as Koji dropped the signed 3.15.2 copy ([#30](https://github.com/doqhu/addict/issues/30)) ([4ad29f9](https://github.com/doqhu/addict/commit/4ad29f9c73a21fa6bdc66c0c9b49e2c333563988))

## [0.4.0](https://github.com/doqhu/addict/compare/v0.3.1...v0.4.0) (2026-11-19)


### Features

* keep the shortcut names fixed on Hyprland and say how to bind them ([#28](https://github.com/doqhu/addict/issues/28)) ([fd1dc4f](https://github.com/doqhu/addict/commit/fd1dc4f608eb1c6ff5353d6e62303066194d79cb))
* offline pairs — offline translations for all 12 pairs (epic 3) ([#27](https://github.com/doqhu/addict/issues/27)) ([5b04e19](https://github.com/doqhu/addict/commit/5b04e194fbec33e9eb87adb3d8178cf206c30fc6))

## [0.3.1](https://github.com/doqhu/addict/compare/v0.3.0...v0.3.1) (2026-11-17)


### Bug Fixes

* upload release assets before immutable publication ([#25](https://github.com/doqhu/addict/issues/25)) ([e45682c](https://github.com/doqhu/addict/commit/e45682ccb281415cebb8cc8790eed7408d8a0f01))

## [0.3.0](https://github.com/doqhu/addict/compare/v0.2.0...v0.3.0) (2026-11-17)


### Features

* my language — choose the language of translation (epic 1) ([#21](https://github.com/doqhu/addict/issues/21)) ([5b78563](https://github.com/doqhu/addict/commit/5b78563a9b0a331dc45a397fd9a529c2b68d11d6))
* Russian Capture — recognize Russian with the rus data (epic 2) ([#23](https://github.com/doqhu/addict/issues/23)) ([ffb0df5](https://github.com/doqhu/addict/commit/ffb0df548ac9de7f3f44275cbc7b31cf7293e60a))

## [0.2.0](https://github.com/doqhu/addict/compare/v0.1.1...v0.2.0) (2026-11-12)


### Features

* **appimage:** ship an x86_64 AppImage and redesign the download dialog ([#13](https://github.com/doqhu/addict/issues/13)) ([4fb85b9](https://github.com/doqhu/addict/commit/4fb85b90df85270982cb200018fe2213efbc46a1))

## [0.1.1](https://github.com/doqhu/addict/compare/v0.1.0...v0.1.1) (2026-11-08)


### Bug Fixes

* **platform:** configure shortcuts on portals without ConfigureShortcuts ([#8](https://github.com/doqhu/addict/issues/8)) ([7ce30eb](https://github.com/doqhu/addict/commit/7ce30eb0ef6ad596f8accdf94ec7a401051f24b3))

## 0.1.0 (2026-10-31)

First release of addict, a hotkey translator for Linux readers of English, Spanish and Catalan.


### Features

* look up a selected or copied word with a global shortcut, and capture text that cannot be selected from the screen with Tesseract OCR
* read offline dictionary articles in English, Spanish and Catalan, with senses, synonyms, transcriptions and Russian translations
* find a word by its dictionary forms, and look up a Russian word the other way, into the reading language
* translate a clicked word in the context of its sentence, the sentence or a chosen definition with DeepL, and cache the answers on disk
* import dictionaries with `addict import`
* use the top-bar icon, Settings, About and login startup
* install as a Flatpak that builds with no network and bundles Tesseract with English, Spanish and Catalan data
