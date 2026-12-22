# Источники данных

Здесь записаны источник и лицензия каждого словаря и корпуса (раздел «Чистая
комната» в `docs/PLAN.md`). Данные Caramba (`latest.clm`, `caramba.redb`) не
используем ни в каком виде.

Скачивает всё `scripts/fetch-data.sh` в `.build/data-cache` (или в
`$PEREKEY_DATA_CACHE`). Скачанное в git не кладём.

Проверено 08.10.2026. Это не юридическое заключение: ниже пересказ текстов
лицензий и официальных разъяснений со ссылками.

## Итог

| Что | Источник | Лицензия | Группа в скрипте |
|---|---|---|---|
| Ранг частоты ru, en и uk | wordfreq 3.2 | данные CC BY-SA 4.0, код Apache-2.0 | `lexicon` |
| Словоформы ru | Hunspell ru_RU (Лебедев) из LibreOffice | BSD-подобная | `lexicon` |
| Словоформы en | SCOWL / ESDB, en_US-large | разрешительная (HPND-подобная) | `lexicon` |
| Символьные n-граммы | wordfreq 3.2: формы от Zipf 2,5 с весом √частоты | данные CC BY-SA 4.0 | `lexicon` |
| Отложенный текст: на нём меряют (дефис, пары), не учат | Википедия ru, en и uk, по одному файлу, снимок 2023-11-01 | CC BY-SA 4.0 (+ GFDL) | `text` |
| Таблица пар слов `pair` (ru, en): какое слово вероятно после какого | Википедия ru и en, по два других файла того же снимка (в модель идут отпечатки пар и подъём, не текст) | CC BY-SA 4.0 (+ GFDL), как у остальной модели | `pairs` |
| Ранг частоты be и kk | Википедия be и kk, снимок 2023-11-01: слова считает `scripts/wiki-freq.py` | CC BY-SA 4.0 (+ GFDL) | `text` |
| Словоформы be | Hunspell be-official из LibreOffice (Грамматическая база bnkorpus.info) | CC BY-SA 4.0 или LGPLv3 | `lexicon` |
| Отложенный корпус | Tatoeba, Stack Exchange (в том числе `ukrainian`), GeoNames, синтетика; для наборов классов стенда ещё tldr-pages, шесть репозиториев с кодом и имена Wikidata | CC0, CC BY 2.0 FR, CC BY-SA, CC BY 4.0, Apache-2.0, MIT, PostgreSQL License | `heldout`, `heavy`, `bench` |
| Настоящие описки en для стенда качества | Список частых описок Википедии, ревизия 1199637275 | CC BY-SA 4.0 | `bench` |
| Запасной словарь ru | OpenCorpora | CC BY-SA 3.0 | `fallback`, только после юриста |
| Запасные словоформы uk | Викисловарь (en.wiktionary) через kaikki.org | CC BY-SA 4.0 + GFDL | `fallback`, только после юриста |

**Словоформ uk в основном наборе нет.** Единственный полный словарь, ВЕСУМ (dict_uk) и всё, что из него собрано, выпущен под CC BY-NC-SA 4.0. Он несовместим с моделью (см. «Отклонены»). Модель uk строим только по wordfreq: частоты, формы и n-граммы, как у ru и en.

**be, kk, uz.** В wordfreq 3.2 нет ни одного из трёх языков (проверено по каталогу
`wordfreq/data` на пине v3.2: файлов `small_`/`large_` для них нет).
Частоты be и kk считаем по Википедии. Словоформы есть только у be. Узбекский
пропущен: см. раздел «Белорусский, казахский, узбекский».

Списки исправлений этапа 4 новых внешних источников не добавляют:

| Что | Откуда | Лицензия |
|---|---|---|
| Аббревиатуры для исправления регистра, `data/<язык>/abbreviations.txt` | Свой список проекта, составлен вручную: названия организаций и терминов — факты, не чужой словарь | GPL-3.0-or-later, как остальные списки в `data/` |
| Слова с «ё» (секция `yo` модели) | Выводятся при сборке из Hunspell ru_RU (пары основ с «ё» и «е») и частот wordfreq | Те же, что у этих источников: BSD-подобная и CC BY-SA 4.0 |
| Исключения ёфикатора, `data/ru/noyo.txt` | Свой список проекта | GPL-3.0-or-later |
| Слова с дефисом, `data/ru/hyphen.txt` | Свой список проекта, по правилам орфографии (Правила 2006 года, §§ 79–86) | GPL-3.0-or-later |

Модель — переработка материалов под CC BY-SA 4.0 плюс разрешительные данные.
Её лицензия — CC BY-SA 4.0. Внутри приложения она распространяется под GPLv3
по одностороннему разрешению Creative Commons.

## Совместимость лицензий

### CC BY-SA 4.0 → GPLv3

- Creative Commons 8 октября 2015 года объявила GPLv3 «BY-SA Compatible
  License» для версии 4.0. Разрешение одностороннее: переработку BY-SA 4.0
  можно выпустить под GPLv3, обратно нельзя.
  [Объявление CC](https://creativecommons.org/2015/10/08/cc-by-sa-4-0-now-one-way-compatible-with-gplv3/),
  [список совместимых лицензий](https://creativecommons.org/share-your-work/licensing-considerations/compatible-licenses/).
- Основание в тексте лицензии: BY-SA 4.0 §3(b)(1) — «The Adapter's License You
  apply must be a Creative Commons license with the same License Elements,
  this version or later, or a BY-SA Compatible License».
  [Legal code 4.0](https://creativecommons.org/licenses/by-sa/4.0/legalcode).
- В совмещённой работе действуют обе лицензии. Условия BY-SA можно выполнить
  способом GPLv3 (§2(a)(5)(B)).
  [CC wiki: ShareAlike compatibility: GPLv3](https://wiki.creativecommons.org/wiki/ShareAlike_compatibility:_GPLv3).
- **Ограничение «or later».** CC внесла в список только GPLv3. Поэтому
  переработку BY-SA нельзя выпустить под «GPLv3 or any later version». FSF
  советует назначить посредника по §14 GPLv3.
  [Список лицензий FSF](https://www.gnu.org/licenses/license-list.html#ccbysa),
  [блог FSF](https://www.fsf.org/blogs/licensing/creative-commons-by-sa-4-0-declared-one-way-compatible-with-gnu-gpl-version-3).
  Следствие: код Perekey остаётся GPL-3.0-or-later, а сборка с моделью
  фактически под GPLv3.

### CC BY-SA 3.0 → 4.0 → GPLv3 (OpenCorpora, старые правки Википедии)

План называет OpenCorpora несовместимой. Это верно для прямого пути и спорно
для пути через 4.0.

- BY-SA 3.0 §4(b): переработку можно распространять под «(ii) a later version
  of this License with the same License Elements as this License». License
  Elements — Attribution и ShareAlike (§1(d)). BY-SA 4.0 подходит.
  [Legal code 3.0](https://creativecommons.org/licenses/by-sa/3.0/legalcode).
- CC подтверждает: вклад в переработку BY-SA 3.0 можно лицензировать под
  «BY-SA 3.0, or a later version of the BY-SA license». Там же: «Currently, no
  non-CC licenses have been designated as compatible with BY-SA 3.0». Значит,
  прямо 3.0 → GPLv3 нельзя.
  [Compatible licenses](https://creativecommons.org/share-your-work/licensing-considerations/compatible-licenses/).
- Wikimedia в 2023 году перевела тексты на 4.0 этим же пунктом 4(b): после
  правки статью можно использовать под 4.0.
  [Legal note](https://meta.wikimedia.org/wiki/Terms_of_use/Creative_Commons_4.0/Legal_note).

**Вывод.** Модель, *производная* от данных под 3.0, по тексту §4(b)(ii) может
выйти под BY-SA 4.0. Переработку под 4.0 по §3(b)(1) можно включить в GPLv3.
Слабые места цепочки:

1. CC не разъясняла двухшаговый путь 3.0 → 4.0 → GPLv3. Официально его никто
   не подтвердил и не запретил.
2. По §8(b) BY-SA 3.0 исходный материал доходит до получателя под 3.0.
   Переход на 4.0 покрывает нашу переработку, но не сами записи источника.
3. Нужна именно переработка (Adaptation). Голая копия списка форм ею не
   является.

Решение: OpenCorpora держим запасным источником. Использовать — только после
консультации юриста.

### Охраняется ли частотная таблица

- Факты авторским правом не охраняются. CC: «Facts are not subject to
  copyright», условия лицензии касаются структуры базы и охраняемого
  содержимого. [CC wiki: Data](https://wiki.creativecommons.org/wiki/Data),
  [CC FAQ](https://creativecommons.org/faq/).
- BY-SA 4.0 считает переработкой только то, что «requiring permission under
  the Copyright and Similar Rights». Если для частот и n-грамм разрешение не
  нужно, ShareAlike их не касается.
- Но есть право изготовителя базы данных. В ЕС — директива 96/9/EC. В России —
  ст. 1334 ГК РФ (база от 10 000 элементов предполагается охраняемой).
  Словарь словоформ под это подходит.
- BY-SA 4.0 прямо лицензирует sui generis права (раздел 4). BY-SA 3.0 Unported
  — нет. CC пишет, что тогда условия 3.0 могут не применяться вовсе, а в
  некоторых странах возможна подразумеваемая лицензия.
  [CC wiki: Data](https://wiki.creativecommons.org/wiki/Data).

Итог: охраняемость счётчиков неясна, это зависит от страны. Поэтому всё равно
выполняем условия лицензий: указываем авторство и лицензируем модель под BY-SA
4.0. Так безопасно при любом ответе.

### GFDL в Википедии

Новые тексты Википедии лицензируются под CC BY-SA 4.0 **и** GFDL. «Reusers
may comply with either license or both».
[Terms of Use §7](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use).
Мы берём только ветку CC BY-SA 4.0. GFDL нам не нужна, её совместимость с GPL
не важна. Тексты «только под GFDL» Википедия импортировать запрещает.

## Кандидаты

### Используем

| Источник | Лицензия | Объём | Формат | Что берём | Вердикт |
|---|---|---|---|---|---|
| [wordfreq](https://github.com/rspeer/wordfreq) 3.2, `large_ru`, `large_en`, `large_uk` | Данные CC BY-SA 4.0, код Apache-2.0 ([README](https://github.com/rspeer/wordfreq#license)) | ru 713 447 форм, 4,5 МБ; en 321 180 форм, 1,5 МБ; uk 443 616 форм, 2,8 МБ | msgpack.gz, 800 корзин centibel | Ранг частоты, дополнительные формы | Да |
| [Hunspell ru_RU](https://github.com/LibreOffice/dictionaries/tree/master/ru_RU), А. Лебедев | BSD-подобная ([README_ru_RU.txt](https://github.com/LibreOffice/dictionaries/blob/master/ru_RU/README_ru_RU.txt)) | 146 269 основ, из них 7 347 с «ё» | `.dic` + `.aff` | Словоформы раскрытием аффиксов | Да |
| [SCOWL / ESDB](https://github.com/en-wl/wordlist) `en_US-large` | Разрешительная, без доп. условий для официальных словарей ([Copyright](https://github.com/en-wl/wordlist/blob/v2/Copyright)) | 0,84 МБ `.dic` | Hunspell zip | Словоформы en | Да |
| [Hunspell be-official](https://github.com/LibreOffice/dictionaries/tree/32b006a2c22a4ac7e8ed3f03346f7b3d85a970a4/be_BY), А. Булойчык и У. Кошчанка, на базе [Граматычнай базы](https://github.com/Belarus/GrammarDB) | «License: CC BY-SA 4.0 or LGPLv3» ([README_be_BY.txt](https://github.com/LibreOffice/dictionaries/blob/32b006a2c22a4ac7e8ed3f03346f7b3d85a970a4/be_BY/README_be_BY.txt)); база — [CC BY-SA 4.0](https://github.com/Belarus/GrammarDB/blob/master/LICENSE.txt), движок GPLv3 | 363 130 основ, 10,6 МБ `.dic`, 0,18 МБ `.aff` (в модели be всего 714 151 форма) | `.dic` + `.aff` | Словоформы be раскрытием аффиксов | Да |
| [Википедия](https://huggingface.co/datasets/wikimedia/wikipedia) be (2 файла, 285 МБ) и kk (181 МБ), снимок 20231101 | CC BY-SA 4.0 + GFDL (ToU) | be 41,3 млн токенов, 390 тыс. слов с числом ≥ 3; kk 29,5 млн токенов, 295 тыс. слов | parquet → `wikifreq/large_<язык>.msgpack.gz` | Ранг частоты, формы, веса n-грамм: слова считает `scripts/wiki-freq.py` в формате wordfreq | Да |
| [Википедия](https://huggingface.co/datasets/wikimedia/wikipedia) ru, en и uk, снимок 20231101, по одному файлу | CC BY-SA 4.0 + GFDL (ToU) | ru 171 МБ, en 188 МБ, uk 182 МБ parquet (файл 00002 из 10) | parquet, чистый текст | Пока ничего: в сборке нет читателя parquet. Задумывалась для n-грамм и прозы отложенного корпуса | Да, но не используется |

**wordfreq.** Код под Apache-2.0, а не MIT; с GPLv3 совместим. Данные
собраны из нескольких доменов
([Exquisite Corpus](https://github.com/LuminosoInsight/exquisite-corpus)).
Для ru: Википедия, субтитры (OpenSubtitles 2018), новости (NewsCrawl,
GlobalVoices), Google Books Ngrams 2012, Twitter. Для en ещё Reddit и OSCAR
(веб). Автор выпускает итоговые частоты под CC BY-SA 4.0 и перечисляет условия
источников: Google Books — «freely used for any purpose», SUBTLEX — разрешение
на любое использование при указании авторов, OpenSubtitles — «may be used with
attribution». Для uk источников пять: Википедия, субтитры (OpenSubtitles 2018), веб (OSCAR),
Twitter и Reddit; условия те же. Данные заморожены на 2021 году
([SUNSET.md](https://github.com/rspeer/wordfreq/blob/master/SUNSET.md)).
Автор просит не конвертировать списки в CSV без атрибуции. Мы переносим
атрибуцию в заголовок модели и в окно «Лицензии».

**Hunspell ru_RU.** Текст в LibreOffice — «Copyright (c) 1997-2008, Alexander
I. Lebedev», условия BSD с пунктом «Modified versions must be clearly marked
as such». Такой пункт GPLv3 допускает (§7(c)). Старая версия лицензии
(1997–2004) разрешала распространять изменения только патчами
([копия в Gentoo](https://ftp.riken.jp/Linux/gentoo-portage/licenses/myspell-ru_RU-AlexanderLebedev)).
Берём именно копию LibreOffice с BSD-текстом. Частот в Hunspell нет: формы без
ранга в wordfreq получают нижнюю корзину.

**Википедия.** (Для be и kk она читается: `scripts/wiki-freq.py` считает слова, см. раздел про них ниже.) Снимок 20231101 сделан после перехода на 4.0 (июнь 2023).
Статьи, которые не правились после перехода, формально остаются под 3.0 — та
же цепочка, что у OpenCorpora. Для символьных n-грамм риск мал: статистика букв
вряд ли переработка в смысле авторского права. Сборщик пошёл запасным путём:
n-граммы считаются по списку wordfreq с весом √(частоты на миллиард) от Zipf
2,5 (`ModelBuild`, docs/classifier.md). Википедия не читается ни сборкой, ни
`perekey-eval`: для parquet нужен `pyarrow` или `duckdb`. Для пар слов (ru и
en) другие файлы того же снимка читает `scripts/wiki-text.py` (`pyarrow`,
закреплён с хэшами) и считает `perekey-model pairs`; группа `pairs` лежит в
`wikipedia-pairs/`, отдельно от отложенной группы `text`, и код сверяет, что
общих файлов нет (`PairSources`). Файлы `text` остаются отложенными.

### Для отложенного корпуса

Отложенный корпус не входит в приложение. Если мы его не распространяем,
условия атрибуции и ShareAlike не срабатывают. Выборку для CI в репозиторий
кладём только из CC0 и синтетики.

| Категория | Источник | Лицензия | Вердикт |
|---|---|---|---|
| Проза | Задумано: Википедия, статьи с `id % 20 == 0`. Сейчас проза — предложения Tatoeba от 8 слов (docs/classifier.md, «Метрика») | CC BY-SA 4.0 | Да, пока не используется |
| Чат, короткие фразы | [Tatoeba](https://tatoeba.org/en/terms_of_use): `sentences_CC0` и `rus/eng/ukr_sentences` | CC0; остальные CC BY 2.0 FR | Да. В репозиторий — только CC0. У uk в CC0 всего 393 предложения из 188 837, поэтому основа — `ukr_sentences` |
| Смешанный ru+en, код | Дампы Stack Exchange 2024-04 на [archive.org](https://archive.org/details/stackexchange): `russian.stackexchange`, `rus.stackexchange`, `ukrainian.stackexchange` (9,5 МБ); `ru.stackoverflow` (1 ГБ) — в `heavy`. Ukrainian Stack Overflow не существует | CC BY-SA 2.5/3.0/4.0, по посту в `ContentLicense` | Да, только локально и в CI, не в репозиторий |
| Речь, замер голоса | [FLEURS](https://huggingface.co/datasets/google/fleurs) (Google): `ru_ru` и `en_us`, раздел `dev`, по 50 записей разных предложений с эталонным текстом. Ревизия `70bb2e8` закреплена, таблицы и архивы — хэшами в `scripts/fetch-data.sh` (группа `speech`) | CC BY 4.0 | Да, только локально (`perekey-voice-probe score`), не в CI, не в репозиторий, не в приложение. Атрибуция нужна, только если мы публикуем записи или тексты |
| Имена, топонимы | [GeoNames](https://www.geonames.org/export/) `cities15000`; личные имена — снимок запроса к [Wikidata](https://www.wikidata.org/wiki/Wikidata:Licensing) в репозитории, `eval/classes/names.wikidata.tsv` (1716 имён, снимок 11.11.2026; мужские, женские и общие личные имена с 8 и более ссылками на другие языки, подписи ru, en, uk) | GeoNames CC BY 4.0; Wikidata CC0 («released into the public domain under Creative Commons Zero») | Да. Снимок, а не источник скрипта: ответ службы меняется с базой. Обновляет вручную `scripts/wikidata-names.sh`. Службе не хватает минуты на ссылки от 5 и больше, поэтому порог 8 |
| Код | Исходники Perekey (наши, GPL-3.0-or-later) + блоки кода из Stack Exchange | — | Да |
| Код для набора `class.code` | Шесть репозиториев на закреплённых ревизиях, группа `bench`: [swift-argument-parser](https://github.com/apple/swift-argument-parser) `38ca4ec` (Apache-2.0), [requests](https://github.com/psf/requests) `3c7baaa` (Apache-2.0), [express](https://github.com/expressjs/express) `43fca52` (MIT), [cobra](https://github.com/spf13/cobra) `adbc881` (Apache-2.0), [nvm](https://github.com/nvm-sh/nvm) `4e8758a` (MIT), [pgvector](https://github.com/pgvector/pgvector) `bcbb135` (PostgreSQL License) | Apache-2.0, MIT, PostgreSQL License: сверено 11.11.2026 по файлу `LICENSE` каждого репозитория на закреплённой ревизии | Да, только локально и в CI, не в репозиторий и не в публичный пакет. Архив ревизии берётся с `codeload.github.com` и закреплён SHA-256; GitHub не обещает, что архив одной ревизии всегда даёт те же байты, при смене хэша `fetch-data.sh bench` остановится на «hash mismatch for code/…» и напечатает новый. Тогда: сверить ревизию и список файлов архива с прежними и поставить новый хэш в `fetch-data.sh` отдельным PR, ничего больше не меняя |
| Команды для набора `class.cli` | [tldr-pages](https://github.com/tldr-pages/tldr), архив коммита `c525fa04…` (main от 11.11.2026 11:09 UTC), английские страницы `pages/<платформа>/*.md`, группа `bench` | CC BY 4.0: `LICENSE.md` репозитория и того же файла в архиве («licensed under the Creative Commons Attribution 4.0 International License»); каталог `scripts/` под MIT и в архив не входит. Сверено 12.11.2026 | Да, только локально и в CI. Атрибуция нужна, если публикуем тексты страниц: набор хранит имена команд, флаги и пути, не описания. Закреплён архив коммита (`codeload.github.com/tldr-pages/tldr/zip/<sha>`), а не ассет релиза: ассет `tldr-pages.en.zip` перезаливают (11.11 и четыре раза 12.11.2026 — разные хэши; тег v2.3 — клиентская спецификация от 03.2025, ассет к нему пересобирают из main), архив коммита не меняется (два скачивания с паузой дали один хэш `3dbea51a…`). Английские страницы коммита побайтно равны прежнему ассету `da659656…` (7620 файлов, сверка по git-хэшам блобов) Кэш — `tldr/tldr-c525fa0.zip` |
| URL, email, пути | Синтетика с фиксированным seed | — | Да |
| Строки-пароли, капча | Синтетика с фиксированным seed | — | Да |
| Опечатки (этап 4а) | Синтетика по схеме клавиатуры | — | Да |
| Настоящие описки, английский (стенд качества, набор `typos.real.en`) | [Wikipedia:Lists of common misspellings/For machines](https://en.wikipedia.org/wiki/Wikipedia:Lists_of_common_misspellings/For_machines), ревизия 1199637275 от 2024-01-27 (99 150 байт), `scripts/fetch-data.sh` (группа `bench`, SHA-256 закреплён) | CC BY-SA 4.0: подвал страницы Википедии, «additional terms may apply» | Да, только локально и в CI, не в репозиторий. Атрибуция нужна, только если мы публикуем случаи (`docs/eval.md`) |

**Пакет случаев.** `perekey-eval cases pack` (`docs/eval.md`, «Пакет случаев») собирает из этого корпуса архив
`layoutbench-v1-e1.tar.zst` и тем самым распространяет предложения и слова: условия атрибуции и ShareAlike для
него действуют. В пакет идут только наборы шага `ci` из источников со строкой «Да» выше: Tatoeba, три сайта
Stack Exchange, список описок Википедии, GeoNames, имена Wikidata, tldr-pages, списки слов. Не идут: исходники
`class.code` (Apache-2.0, MIT, PostgreSQL License: правила пакета их не пускают), `ru.stackoverflow.com`,
`social.ru` и всё, чья лицензия не подтвердилась. `ATTRIBUTION.md` пакета называет источники и лицензии, а
`meta.ref` случая ведёт к странице с автором. Публикация решена (РЕ4, 01.12.2026): ассет выпуска `layoutbench-v1`; лицензии по наборам — `docs/layoutbench-release.md`.

Tatoeba и GeoNames обновляются без версий, старых файлов не хранят. Поэтому
скрипт берёт их снимки от 22.12.2026 из Архива интернета и сверяет SHA-256.
Если снимок не отвечает, скрипт берёт файл с самого сайта, пока его хэш тот же.
Раньше он качал свежие файлы: кэш CI истёк, выборка сменилась, и порог личного
словаря в `scripts/eval.sh` упал без правок кода (PR #62). Как перейти на новый
снимок, написано в `scripts/fetch-data.sh` над списком источников.

У Stack Exchange свои требования к атрибуции: ссылка на вопрос и на профиль
автора ([license.txt](https://archive.org/download/stackexchange/license.txt)).
Они нужны, только если мы публикуем тексты. Поэтому посты в репозиторий не
кладём.

### Настоящие описки: лицензии по первоисточнику (проверено 11.11.2026)

Для наборов `typos.real.*` стенда качества (`docs/eval.md`, «Наборы правок слова»).
Правило плана: источник, чью лицензию нельзя подтвердить по первоисточнику, не идёт ни в
`fetch-data.sh`, ни в публичный пакет; его набор строится только из файла, который
человек положил сам.

| Источник | Что заявлено | Что нашли в первоисточнике | Вердикт |
|---|---|---|---|
| Список частых описок Википедии (en), страница «For machines» | CC BY-SA 4.0 | Подвал страницы: «Text is available under the Creative Commons Attribution-ShareAlike 4.0 License; additional terms may apply». Страница защищена, последняя ревизия 1199637275 (27.01.2024), 99 150 байт; пары `описка->слово`, у части несколько исправлений через запятую или фразы | Да. Ревизия и хэш закреплены в `fetch-data.sh`, группа `bench` |
| RUSpellRU (SpellRuEval, Dialogue 2016), в составе [ai-forever/spellcheck_benchmark](https://huggingface.co/datasets/ai-forever/spellcheck_benchmark) | MIT («All our datasets are published by MIT License», карточка набора) | Карточка набора не даёт лицензии подмножествам; тексты собраны из LiveJournal, исправлены вручную. Страница соревнования `dialog-21.ru/evaluation/2016/spelling_correction/` отвечает 404, лицензии организаторов не нашли | Нет. MIT ставит перепаковщик, права на сами тексты ЖЖ он выдать не может. Только файл человека |
| GitHubTypoCorpusRu, там же | MIT (карточка и SAGE) | Исходный [GitHub Typo Corpus](https://github.com/mhagiwara/github-typo-corpus): «The copyright and license terms of the individual commits and texts contained in the dataset follow the terms of the repositories they belong to»; распространяется на условиях Acceptable Use Policies GitHub, раздел 5; своей лицензии у набора нет | Нет. Права следуют за лицензией каждого репозитория |
| Birkbeck spelling error corpus (Р. Миттон), en | CC BY-NC-SA 3.0 по записи Oxford Text Archive (`ota:0643`), по поисковой выдаче | Страницу [OTA](https://ota.bodleian.ox.ac.uk/repository/xmlui/handle/20.500.12024/0643) из этой среды открыть не удалось (сокет закрыт), условия на странице [Миттона](https://www.dcs.bbk.ac.uk/~roger/corpora.html) — только про разрешение Cambridge University Press и Д. Холбрука на часть данных | Нет. Не подтверждено по первоисточнику, а условие NonCommercial несовместимо с распространением. Только файл человека |

### Отклонены или в запасе

| Источник | Лицензия | Проблема | Вердикт |
|---|---|---|---|
| [OpenCorpora](https://opencorpora.org/?page=downloads), словарь ~5 млн форм | CC BY-SA 3.0 ([подвал сайта](https://github.com/OpenCorpora/opencorpora/blob/master/templates/footer.tpl)) | Цепочка 3.0 → 4.0 → GPLv3 не подтверждена (см. выше). Словарь — переработка словаря АОТ ([обсуждение](https://qna.habr.com/q/28343)) | Запас, после юриста |
| [pymorphy3-dicts-ru](https://pypi.org/project/pymorphy3-dicts-ru/) / pymorphy2-dicts | Код MIT, данные CC BY-SA 3.0 | То же, что OpenCorpora, плюс бинарный DAWG | Нет. При нужде брать XML OpenCorpora |
| [АОТ](https://github.com/sokirko74/aot) (морфология Сокирко) | LGPL-2.1 в репозитории `aot`; в [`morph_dict`](https://github.com/sokirko74/morph_dict) файла лицензии нет | LGPL совместима с GPLv3. Но словарь основан на словаре Зализняка; права на основу не ясны | Запас: дополнить ru формами с «ё» |
| Hunspell [ru-aot](https://packages.altlinux.org/en/p9/srpms/hunspell-ru-aot) (Я. Резцов) | LGPL по данным упаковщиков ([SourceForge seman](https://sourceforge.net/projects/seman/): LGPLv2) | То же, что АОТ | Запас |
| [Leipzig Corpora Collection](https://wortschatz.uni-leipzig.de/en/usage) | Загрузки CC BY, остальное CC BY-NC | Предложения из новостей и веба; права на сами тексты Лейпциг не передаёт. Страницу условий проверить не удалось (защита от ботов) | Нет |
| [Taiga](https://tatianashavrina.github.io/taiga_site/) | Заявлена CC BY-SA 3.0 | Тексты журналов и соцсетей; права авторов не очищены. Проверено 11.11.2026: главная страница пишет «CC BY-SA 3.0», страница загрузок ([downloads](https://tatianashavrina.github.io/taiga_site/downloads)) лицензии не называет, сегмент соцсетей лежит по сокращённой ссылке (bit.ly) без размера и хэша и сопровождён оговоркой «для личных и исследовательских целей» | Нет. Набор `social.ru` стенда не строится |
| [OpenSubtitles / OPUS](https://opus.nlpl.eu/OpenSubtitles.php) | Лицензии нет, просьба указать источник | Субтитры — производные от фильмов | Нет. Косвенно есть в wordfreq как частоты |
| Корпуса из Common Crawl (OSCAR, CC-100, mC4, FineWeb-2, CulturaX) | Обёртка CC0 или ODC-By | По [условиям Common Crawl](https://commoncrawl.org/terms-of-use) права третьих лиц на тексты остаются, риск на пользователе | Нет |
| Hunspell kk_KZ ([taem/hunspell-kk](https://github.com/taem/hunspell-kk), 53 тыс. основ из aspell-kk) | «GNU GPL 2.0 or above, GNU LGPL 2.1 or above, MPL 1.1 or above» ([README_kk_KZ.txt](https://github.com/taem/hunspell-kk/blob/master/README_kk_KZ.txt)) | Данные GPL/LGPL/MPL. Включённые в файл модели, они обязывают отдать весь файл под GPL: CC BY-SA 4.0 этого не допускает, обратный путь BY-SA → GPLv3 открыт. Годилось бы только при решении, что kk.pklm выходит под GPLv3 | Запас: вопрос 9 |
| [Apertium](https://github.com/apertium) bel, kaz, uzb | GPL-3.0 (по метаданным GitHub) | То же, что для kk_KZ: данные GPL в файле под BY-SA | Нет |
| Узбекский Hunspell | Не нашёл ни в LibreOffice, ни среди открытых репозиториев GitHub | — | Нет |
| [ВЕСУМ / dict_uk](https://github.com/brown-uk/dict_uk) (А. Рисін, В. Старко) | Данные CC BY-NC-SA 4.0, код GPL-3.0 ([README](https://github.com/brown-uk/dict_uk/blob/v6.7.5/README.md#ліцензія-)); с 2018 года ([коммит](https://github.com/brown-uk/dict_uk/commit/c4748edf79c05cd20d169fdaf69f8345a9938ef7)) | Условие NonCommercial. BY-SA §3(b) требует отдать переработку под BY-SA или совместимую лицензию, а «NC» — дополнительное ограничение, которого нет ни в BY-SA, ни в GPLv3 | Нет |
| Hunspell uk_UA из LibreOffice ([`uk_UA/`](https://github.com/LibreOffice/dictionaries/tree/32b006a2c22a4ac7e8ed3f03346f7b3d85a970a4/uk_UA)), 350 657 основ | [README_uk_UA.txt](https://github.com/LibreOffice/dictionaries/blob/32b006a2c22a4ac7e8ed3f03346f7b3d85a970a4/uk_UA/README_uk_UA.txt): «licensed under MPL 1.1»; так же пишет [distr/hunspell/README.md](https://github.com/brown-uk/dict_uk/blob/master/distr/hunspell/README.md) автора | Это сборка ВЕСУМ 6.7.5: `.dic` и `.aff` совпадают байт в байт с `hunspell-uk_UA_6.7.5.zip` из релиза dict_uk. Исходные данные NC, а заявление про MPL 1.1 противоречит им. Даже если авторы вправе так лицензировать свою сборку, MPL 1.1 несовместима с GPLv3 (FSF) и требует оставить изменённые файлы под MPL | Нет. Файл не пиннится |
| UniMorph [`ukr.xz`](https://github.com/unimorph/ukr), pymorphy2-dicts-uk, морфология LanguageTool uk | Автоматические сборки ВЕСУМ; README UniMorph: CC BY-NC-SA ([README](https://github.com/unimorph/ukr/blob/master/README.md)) | То же, что ВЕСУМ | Нет |
| UniMorph [`ukr`](https://github.com/unimorph/ukr) (из Викисловаря) | CC BY-SA 3.0 | 20 905 форм, меньше kaikki, а путь тот же 3.0 → 4.0 → GPLv3 | Нет, kaikki полнее |
| Викисловарь через [kaikki.org](https://kaikki.org/dictionary/Ukrainian/index.html) (wiktextract, дамп enwiktionary 2026-09-02) | CC BY-SA 4.0 + GFDL ([kaikki](https://kaikki.org/dictionary/rawdata.html), [Copyrights](https://en.wiktionary.org/wiki/Wiktionary:Copyrights)) | 55 300 лемм, 418 тыс. форм, 287 МБ JSONL. Старые правки были под 3.0 (цепочка как у OpenCorpora), формы — база данных (право изготовителя), файл обновляется на месте и не пиннится. Даёт +0,5 п. п. покрытия (см. ниже) | Запас, `fallback`, после юриста |
| Tatoeba (не CC0) в модели | CC BY 2.0 FR | Список FSF называет совместимой с GPL CC BY 4.0, про версию 2.0 не говорит. Модели фразы не нужны | Только отложенный корпус |

## Украинский: словоформы и цена отказа от них

Проверено 08.10.2026 на 919 525 токенах Tatoeba `ukr` (188 837 предложений):

| Набор | Покрытие токенов |
|---|---|
| wordfreq `large_uk` (443 616 форм) | 98,66 % |
| Викисловарь kaikki (418 тыс. форм) отдельно | 96,52 % |
| wordfreq + Викисловарь | 99,17 % |

Без словаря словоформ модель uk опирается только на wordfreq. Незнакомыми
остаются 1,3 % токенов против 0,8 % с Викисловарём. Для сравнения, полный
ВЕСУМ даёт миллионы форм, но он закрыт условием NC. Редкие падежные формы и
свежие слова модель получит из n-грамм, а не из словаря: ошибок
«слово/не слово» на редких формах будет больше. На решение о раскладке это
влияет слабо, пока слово переключается по нескольким признакам.

## Белорусский, казахский, узбекский

Проверено 09.10.2026. Покрытие — доля слов Tatoeba, которые модель знает
(`perekey-eval coverage`, сборка `scripts/build-model.sh --languages …`):

| Язык | Частоты | Словоформы | Токенов Tatoeba | Покрытие |
|---|---|---|---|---|
| be | Википедия be | Hunspell be-official | 84 590 (14 427 предложений) | 96,37 % (только Википедия: 95,16 %) |
| kk | Википедия kk | нет | 28 641 (4 575 предложений) | 94,50 % |
| uz | нет | нет | — | модель не строим |

Для сравнения, uk по wordfreq даёт 98,68 %. Held-out пар en ↔ be и en ↔ kk — Tatoeba (Википедия обучающая): `docs/classifier.md`, «en ↔ be и en ↔ kk». be включён, kk нет. Википедия мала (30–40 млн токенов
против миллиардов у wordfreq), поэтому покрытие ниже. У kk 2 239 из 28 641
токенов вне алфавита: в Tatoeba есть казахские фразы латиницей.

**Как считаем.** `scripts/wiki-freq.py` переводит текст в нижний регистр,
режет на слова, оставляет слова только из букв алфавита, апострофа и дефиса и
пишет слова с числом вхождений ≥ 3 в список wordfreq `cB`, где Zipf =
log10(число · 10⁹ / все токены). Дальше сборщик идёт тем же путём, что для
wordfreq: ранг, вес n-грамм от Zipf 2,5. Одни и те же parquet дают один и тот же
файл: они пиннятся. Нужны `pyarrow` и `msgpack` (шаг подготовки, не
приложение). Данные — счётчики слов, то есть факты; условие BY-SA 4.0 и
рассуждение раздела «Охраняется ли частотная таблица» к ним применимы так же,
как к частотам wordfreq. Авторство: Википедия, CC BY-SA 4.0, в заголовке
модели.

**be.** Hunspell be-official выпущен под «CC BY-SA 4.0 or LGPLv3», как и его
база. Берём ветку CC BY-SA 4.0: она та же, что у модели. Условие BY-SA
указать изменения выполняем в заголовке модели. Старая версия правописания (2008) —
официальная, она совпадает с Википедией be.

**kk.** Единственный словарь, Hunspell kk_KZ, под GPL/LGPL/MPL. Без него
покрытие 94,50 %. Выпуск kk.pklm под GPLv3 вместо BY-SA 4.0 возможен (путь BY-SA 4.0 → GPLv3
открыт), но это решение юриста и владельца; см. вопрос 9.

**uz.** Раскладок Uzbek в macOS две: `Uzbek-Cyrillic` и `Afghan Uzbek`
(арабская графика). Латинской нет (проверено по
`AppleKeyboardLayouts-L.dat`). Для переключателя неверной раскладки имеет
смысл только кириллица: латинская узбекская раскладка — тот же QWERTY, и
переключать с английской было бы нечего. Но Википедия uz пишется латиницей:
кириллицы в ней 0,94 млн букв из 291 млн, после подсчёта остаётся 6 358 слов
с числом ≥ 3. Tatoeba `uzb` — 1 235 предложений обоих алфавитов. Переводить
латиницу в кириллицу по правилам нельзя: е/э, ц, ё и ъ/ь нельзя восстановить
из латиницы без словаря. Вывод: данных под совместимой лицензией для
кириллицы нет, uz пропущен. Вернуться, когда появится кириллический корпус
с открытой лицензией.

## Что выполнить при выпуске

1. Положить в бандл файл лицензий данных: авторы, ссылки, тексты BY-SA 4.0 и
   BSD-лицензии Лебедева.
2. Записать в заголовок модели список источников и «CC BY-SA 4.0».
3. Пометить словоформы ru как изменённую версию словаря Лебедева.
4. Указать в README: код — GPL-3.0-or-later, модель — CC BY-SA 4.0, сборка —
   GPLv3.

## Открытые вопросы (к юристу)

1. Можно ли пройти 3.0 → 4.0 → GPLv3 для OpenCorpora? От ответа зависит, нужен
   ли запасной словарь.
2. Охраняются ли частоты и n-граммы правом изготовителя базы (ст. 1334 ГК РФ,
   директива 96/9/EC)? Действует ли BY-SA 3.0 Unported на такие права?
3. Назначать ли посредника по §14 GPLv3 (например, Creative Commons), чтобы
   сборка с моделью могла перейти на будущую GPL?
4. Под какой лицензией принимать правки списков в `data/<язык>/`: только
   GPL-3.0-or-later или ещё и CC BY-SA 4.0, чтобы модель оставалась под BY-SA
   4.0? См. `data/README.md`.
5. Подтвердить у автора, что BSD-текст словаря Лебедева заменил старую
   лицензию «только патчи». Сайт автора не открылся.
6. Нужна ли отдельная атрибуция OpenSubtitles и Twitter, если мы берём только
   частоты wordfreq? То же для OSCAR и Reddit в uk и en.
7. Можно ли использовать Hunspell uk_UA, если авторы ВЕСУМ сами выпустили сборку
   под MPL 1.1, хотя данные у них CC BY-NC-SA? Нужен письменный ответ авторов
   (arysin@gmail.com). Даже с ним MPL 1.1 не совместима с GPLv3, поэтому нужна
   ещё и двойная лицензия GPL/LGPL.
8. Годится ли Викисловарь (kaikki) как запас для uk при цепочке 3.0 → 4.0 →
   GPLv3 и праве изготовителя базы? Выигрыш мал (+0,5 п. п.), поэтому по
   умолчанию его не берём.
9. Выпускать ли kk.pklm под GPLv3 (а не BY-SA 4.0), чтобы взять Hunspell
   kk_KZ под GPL 2+/LGPL 2.1+/MPL 1.1+? Выигрыш измерить до решения.
10. Википедия be и kk, как и uk: старые правки остались под 3.0 (цепочка
    3.0 → 4.0 → GPLv3). Для счётчиков слов риск мал, но не нулевой.

## Не юридические вопросы

- Сколько форм даёт раскрытие ru_RU.aff — измерить на шаге 2. Цель плана —
  1–5 млн; wordfreq добавляет 713 тыс.
- Сборщику нужен читатель parquet (`duckdb` или `pyarrow`) только на этапе
  подготовки текста. В приложение он не попадает.
- Распаковка дампов Stack Exchange требует `7z`.
