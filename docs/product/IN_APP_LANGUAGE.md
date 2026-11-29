# Product language: «эфир» inside the app

## Purpose

Use the ordinary Russian word «эфир» as contextual product language inside the app, not as a replacement for the app's unresolved product name. The app name, package identifiers, launcher label, store listing and brand assets are intentionally unchanged by this document.

This is a UX/content direction, not a trademark clearance or a method to bypass third-party rights. Before public launch, legal counsel should review any prominent or repeated use of «эфир» as a source identifier, including feature names, promotional copy and store materials.

## Language principles

- Use «эфир» only where it naturally describes a live broadcast, a shared stream, or recent activity.
- Do not append «эфир» to every screen, button or setting.
- Keep navigation labels short and functional.
- Do not imply that social, online-radio or cloud-catalog functions are live until they are actually implemented and connected.
- Distinguish local phone music from online content.
- Keep the existing Soft Graphite visual system and restrained turquoise accent.

## Suggested information architecture and copy

### Home
- Section: «Сейчас в эфире» — only when a live stream or live activity feed exists.
- Section: «Недавно звучало» — playback history when available.
- Section: «Подборки для тебя» — recommendations.
- Empty state: «Здесь появятся твои музыкальные обновления».

### Radio
- Screen title: «Радио».
- Live badge: «В эфире» — only while a station is actually broadcasting.
- Track metadata: «Сейчас звучит».
- History: «Недавно звучало».
- Empty state: «Радиостанции появятся здесь после подключения онлайн-каталога».

### Music and player
- Keep the primary screen title «Музыка» or «Плеер».
- Player status may say «Сейчас играет».
- For an actual live stream, show «Прямой эфир» and a live indicator.
- Do not label ordinary local playback as «Прямой эфир».

### Social and messaging (future capability)
- Possible feed name: «Общий поток» rather than a generic «Общий эфир».
- Activity label: «Друзья слушают».
- Sharing action: «Поделиться треком».
- Message composer and inbox remain «Сообщения» / «Личные сообщения».
- Avoid «Отправить в эфир» unless it truly publishes to a shared public feed.

### Profile
- Keep «Профиль», «Моя музыка», «Избранное» and «История».
- If a real activity feed is later introduced, use «Моя активность» with an optional explanatory caption «Что звучало и чем делились».

## Implementation sequence

1. Apply only copy changes to existing, working screens; do not create placeholder navigation that appears functional.
2. Keep online radio, shared feeds and messaging visibly marked as unavailable until their backends and user flows work.
3. Review all changed strings for consistency and accessibility.
4. Run Flutter analysis and tests on the feature branch.
5. Review the rendered UI before merging. Do not trigger an Android APK build until separately authorized.

## Legal caution

The word «эфир» is an ordinary dictionary word, but use as a prominent name for an app, feature or service can still be assessed under trademark law. Context, similarity, related goods/services and the earlier mark's specification matter. This product-language approach does not itself establish freedom to use the word.
