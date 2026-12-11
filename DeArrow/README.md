# DeArrow

Standalone iOS YouTube tweak that replaces clickbait titles and thumbnails with community
submissions from the [DeArrow](https://dearrow.ajay.app/) API (`sponsor.ajay.app` and
`dearrow-thumb.ajay.app`).

Links only system frameworks (`Foundation`, `UIKit`, `ImageIO`, `CoreGraphics`) with no
`CydiaSubstrate` dependency, and guards every hooked method against its exact Objective-C
type encoding before installing.

## Settings

Registers under **YouTube Settings → Tweaks → DeArrow** via `YouGroupSettings`
(`+[YTSettingsGroupData tweaks]`, category `0x64617272`), with four controls:

- **Enable DeArrow** (default ON) — live toggle restoring/reapplying active nodes
- **Replace titles** (default ON)
- **Replace thumbnails** (default ON)
- **Clear DeArrow cache**

If `YouGroupSettings` is absent, falls back to the Account settings group.

## Attribution & License

Licensed under the [MIT License](LICENSE).

Adapts the YouTube 21.47.6 Elements hook targets (`ELMImageNode`
`downloadImageWithURL:shouldRetry:callbackQueue:downloadProgress:completion:`,
`cachedImageWithURL:callbackQueue:completion:`, `ELMTextNode` `controllerDidApplyProperties`,
and `/vi/` + `/vi_webp/` video ID extraction) from
[itzzace/ytkace](https://github.com/itzzace/ytkace)
(`Tweak/Features/SponsorBlock/DeArrow.mm`, MIT License, Copyright (c) 2026 YTKACE contributors).

Uses the public DeArrow branding and thumbnail endpoints operated by Ajay Ramachandran
(`https://sponsor.ajay.app/api/branding`, `https://dearrow-thumb.ajay.app/api/v1/getThumbnail`).

## Build & Tests

With Theos (Linux or macOS, used by `.github/actions/build-tweaks`):

```sh
make -C DeArrow clean package DEBUG=0 FINALPACKAGE=1
```

Standalone on macOS (without Theos):

```sh
make -C DeArrow           # DeArrow/build/DeArrow.dylib
make -C DeArrow test-app  # DeArrow/build/DeArrowTests.app (iOS Simulator host)
```
