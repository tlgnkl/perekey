# layoutbench-v1: выпуск пакета случаев

Пакет `layoutbench-v1-e1` — случаи набора для замера переключателей раскладки (`docs/eval.md`, «Пакет случаев»).
Решение РЕ4 от 01.12.2026: публикуем ассетом выпуска GitHub. Этот файл — заметка к выпуску (ниже, по-русски и
по-английски) и таблица лицензий. Релиз, тег и загрузку делает владелец.

## Что куда загружать

| Файл | SHA-256 |
|---|---|
| `layoutbench-v1-e1.tar.zst` (1 465 402 байта) | `815e2a50954d289db0793cf0973f7863e030db1439f2e6c7a6d21843bc949e3b` |
| `layoutbench-v1-e1.tar.zst.sha256` | строка `shasum -a 256 -c` для файла выше |
| `layoutbench-v1-e1.tar.sha256` | хэш tar до сжатия: `53d0bb939507b2bc1ee691e5bf4a42ba91de791e0eb2363e73aaf69b7ac81b1e` |

Адрес ассета: `https://github.com/tlgnkl/perekey/releases/download/layoutbench-v1/layoutbench-v1-e1.tar.zst`.
Хэш tar не зависит от версии `zstd`, хэш `.tar.zst` получен с `zstd 1.5.7` (уровень 19, один поток). Пакет собран на
`main` `2437456` (28 наборов, 37 221 случай); откуда числа и почему хэш не равен прежнему — `docs/eval-results.md`.
Проверка файла после загрузки: `shasum -a 256 layoutbench-v1-e1.tar.zst`, затем
`scripts/quality.sh --pack <адрес> --pack-sha256 <хэш>` (проверка хэша обязательна).

## Набор → источник → лицензия

Лицензия по источнику, а не по имени набора: `PackPolicy` сверяет каждый файл, который читает набор, с источниками
набора, и файл вне списка останавливает сборку. `ATTRIBUTION.md` пакета (из `PackSource`) повторяет таблицу «источник →
лицензия → что требует → где выполнено».

| Набор | Источник | Лицензия |
|---|---|---|
| `prose.tatoeba`, `chat.tatoeba`, `prose.uk`, `typos.none`, `typos.synth.equal`, `typos.synth.neighbor`, `typos.synth.swap`, `typos.cold.en`, `typos.cold.ru`, `typos.cold.swap.en`, `typos.cold.swap.ru`, `hyphen`, `yo`, `doublecap` | Tatoeba (предложения ru, en, uk) | CC BY 2.0 FR; часть предложений CC0 |
| `lang.rus-se`, `lang.russian-se`, `mixed.uk-se` | Stack Exchange: сайты `rus`, `russian`, `ukrainian` (дамп 2024-04, archive.org) | CC BY-SA 3.0 (1 020 постов) и 4.0 (965 постов), по лицензии каждого поста; 2.5 — ни одного |
| `typos.real.en` | Википедия: список частых описок (ревизия 1199637275), предложения Tatoeba для прогрева | CC BY-SA 4.0; Tatoeba как выше |
| `class.frequent`, `class.short`, `class.short.same`, `class.collision`, `protect.url`, `protect.captcha`, `protect.numbers`, `protect.password` | Слова по правилам из частот wordfreq, словарей Hunspell ru_RU и SCOWL en_US-large; прогрев — Tatoeba | wordfreq: данные CC BY-SA 4.0; Hunspell ru_RU: BSD-подобная (Лебедев); SCOWL: HPND-подобная (Аткинсон); Tatoeba как выше |
| `class.names` | Те же списки слов, GeoNames `cities15000`, имена Wikidata, Tatoeba | CC BY 4.0 (GeoNames), CC0 (Wikidata), остальное как выше |
| `class.cli` | tldr-pages (имена команд, флаги, пути, не описания), списки слов, Tatoeba | CC BY 4.0 (tldr-pages), остальное как выше |

Не в пакете (причина — в `PackPolicy.excluded`): `class.code` (текст — код шести репозиториев под Apache-2.0, MIT и
PostgreSQL License; публичный пакет их не берёт), наборы из `ru.stackoverflow.com` и наборы только уровня `full`.
`social.ru` и `typos.real.ru` не построены: лицензия источников не подтвердилась (`data/SOURCES.md`).

### Что требует лицензия и где пакет это выполняет

| Источник | Требование | Где выполнено |
|---|---|---|
| Tatoeba | Указать авторов, дать ссылку на лицензию, отметить изменения (CC BY 2.0 FR) | `ATTRIBUTION.md`; `meta.ref` случая (`tatoeba:<язык>#<id>`) ведёт на страницу предложения с автором; изменение — только нарезка на шаги |
| Stack Exchange | Автор и ссылка на каждый пост, ссылка на лицензию, текст остаётся под своей лицензией (CC BY-SA) | `attribution-se.tsv`: пост, тип, сайт, ссылка, автор (`user:<n>` = профиль `https://<сайт>/users/<n>`), лицензия; блоки кода вырезаны |
| Википедия, список описок | Указать авторов, ссылку на лицензию, оставить под CC BY-SA 4.0 | `ATTRIBUTION.md` (ревизия, правщики английской Википедии); слова остаются в файле случаев |
| GeoNames | Указать GeoNames, ссылка на CC BY 4.0 | `ATTRIBUTION.md`, `NOTICES.md` |
| Wikidata | Ничего (CC0) | `ATTRIBUTION.md` |
| tldr-pages | Указать авторов (tldr-pages contributors), ссылка на CC BY 4.0 | `ATTRIBUTION.md`, `NOTICES.md`; описаний страниц в пакете нет |
| Hunspell ru_RU | Сохранить уведомление об авторском праве и условия BSD, не использовать имя автора для рекламы, пометить изменения | `NOTICES.md` (текст целиком) |
| SCOWL | Сохранить уведомление «Copyright 2000-2026 Kevin Atkinson» и разрешение в сопровождающих документах | `NOTICES.md` (текст целиком) |
| wordfreq | Данные CC BY-SA 4.0; указать Google Books Ngrams, OpenSubtitles, SUBTLEX и другие источники частот | `NOTICES.md` |

### Лицензия самого пакета

`LICENSE` пакета — CC BY-SA 4.0, и только для того, что добавил стенд: выбор и порядок случаев, сценарии, токены, метки.
Текст каждого случая остаётся под лицензией источника; пакет — подборка, и ни один источник не перелицензируется.
Из Stack Exchange в пакете 1 020 постов под CC BY-SA 3.0 и 965 под CC BY-SA 4.0: каждый остаётся под своей лицензией,
у каждого в `attribution-se.tsv` есть ссылка на пост, автор и лицензия. Пост под CC BY-SA 2.5 (в этой сборке их нет)
остался бы под 2.5, и `attribution-se.tsv` назвал бы его.
Лицензию кода Perekey (GPL-3.0-or-later) этот пакет не затрагивает: кода в нём нет.

## Заметка к выпуску (русский)

**layoutbench-v1** — случаи набора для замера переключателей раскладки: что делают пальцы человека (в том числе при
неверной раскладке) и какой текст он хотел. Любой переключатель играет те же случаи, оценивается только итоговый
текст поля. В пакете 28 наборов, 37 221 случай (русский, английский, украинский; проза, чат, описки, имена, команды,
пароли, ссылки).

- **Лицензия.** Текст каждого случая — под лицензией своего источника (Tatoeba CC BY 2.0 FR, Stack Exchange CC BY-SA
  3.0/4.0, Википедия CC BY-SA 4.0, GeoNames и tldr-pages CC BY 4.0, Wikidata CC0, списки слов — их условия).
  Авторы — в `ATTRIBUTION.md`, `NOTICES.md` и `attribution-se.tsv`. Наша разметка — CC BY-SA 4.0 (`LICENSE`).
- **Хэши.** `layoutbench-v1-e1.tar.zst`: SHA-256 `815e2a50954d289db0793cf0973f7863e030db1439f2e6c7a6d21843bc949e3b`;
  tar внутри: `53d0bb939507b2bc1ee691e5bf4a42ba91de791e0eb2363e73aaf69b7ac81b1e` (не зависит от версии `zstd`).
- **Как использовать.** `zstd -dc layoutbench-v1-e1.tar.zst | tar -x`, затем
  `perekey-eval play --cases layoutbench-v1-e1/cases --model <модели> --layouts <раскладки> --out run` и
  `perekey-eval report run`. Исходы (`ok`, `harm`, `fixed`, `miss`, `botched`) и формат случая — в `README.md` пакета.
  Своя программа играется через тот же стенд (`docs/eval.md`). Для числа, которое публикуете, берите часть `test`.
- **Воспроизведение.** `perekey-eval cases pack --tier ci` собирает такой же пакет из источников; Tatoeba и GeoNames
  не закреплены, поэтому другой снимок даст другие байты. Эталон — этот файл.

## Release note (English)

**layoutbench-v1** is a set of typing cases for measuring keyboard-layout switchers: what a person's fingers do
(including in the wrong layout) and the text they meant. Any switcher plays the same cases, and only the final text
of the field is scored. 28 sets, 37,221 cases (Russian, English, Ukrainian; prose, chat, typos, names, commands,
passwords, links).

- **License.** The text of each case keeps the license of its source (Tatoeba CC BY 2.0 FR, Stack Exchange CC BY-SA
  3.0/4.0, Wikipedia CC BY-SA 4.0, GeoNames and tldr-pages CC BY 4.0, Wikidata CC0, the word lists under their own
  terms). Authors are in `ATTRIBUTION.md`, `NOTICES.md` and `attribution-se.tsv`. Our annotation is CC BY-SA 4.0
  (`LICENSE`).
- **Hashes.** `layoutbench-v1-e1.tar.zst`: SHA-256 `815e2a50954d289db0793cf0973f7863e030db1439f2e6c7a6d21843bc949e3b`;
  the tar inside: `53d0bb939507b2bc1ee691e5bf4a42ba91de791e0eb2363e73aaf69b7ac81b1e` (independent of the `zstd`
  version).
- **Usage.** `zstd -dc layoutbench-v1-e1.tar.zst | tar -x`, then
  `perekey-eval play --cases layoutbench-v1-e1/cases --model <models> --layouts <layouts> --out run` and
  `perekey-eval report run`. The outcomes (`ok`, `harm`, `fixed`, `miss`, `botched`) and the case format are in the
  pack's `README.md`. Another program plays through the same bench (`docs/eval.md`). Use the `test` part for numbers
  you publish.
- **Reproducing.** `perekey-eval cases pack --tier ci` builds the same pack from the sources; Tatoeba and GeoNames
  are not pinned, so another snapshot gives other bytes. This file is the reference.
