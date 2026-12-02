# Notices of third parties

The words of the class sets (`class.*`, `protect.*`) are picked by rules from the word lists below, and the pack
keeps the picked words. The notices that the licenses of the lists ask for are repeated here. The text of the
sentences, their authors and their licenses are in `ATTRIBUTION.md` and `attribution-se.tsv`.

## Hunspell ru_RU (Russian spelling dictionary of LibreOffice)

The pack holds words picked from `ru_RU.dic`, a modified form of the dictionary (the choice and the case marks are
the pack's; the words are not changed). The notice of the dictionary (`README_ru_RU.txt`):

> Copyright (c) 1997-2008, Alexander I. Lebedev
>
> All rights reserved.
>
> Redistribution and use in source and binary forms, with or without modification, are permitted provided that the
> following conditions are met:
> * Redistributions of source code must retain the above copyright notice, this list of conditions and the
>   following disclaimer.
> * Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the
>   following disclaimer in the documentation and/or other materials provided with the distribution.
> * Modified versions must be clearly marked as such.
> * The name of Alexander I. Lebedev may not be used to endorse or promote products derived from this software
>   without specific prior written permission.
>
> THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED
> WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
> PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT,
> INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE
> GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
> LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
> OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

Modifications to the dictionary at LibreOffice: 2012-08-24, Laszlo Nemeth, `ru_RU.aff` (not used by the pack).
Source: <https://github.com/LibreOffice/dictionaries/tree/master/ru_RU>.

## SCOWL, en_US-large Hunspell dictionary

The pack holds words picked from `en_US-large.dic` (SCOWL 2026.02.25), <https://wordlist.aspell.net>:

> Copyright 2000-2026 by Kevin Atkinson
>
> Permission to use, copy, modify, distribute, and sell any part of SCOWLv2, or word lists created from it, is
> hereby granted without fee, provided that the above copyright notice appears in all copies and that both the
> above copyright notice and this notice appear in supporting documentation. Kevin Atkinson makes no
> representations about the suitability of this database for any purpose. It is provided "as is" without express
> or implied warranty.

SCOWL is derived from many sources, most of which are in the Public Domain; the primary source of words are 12dicts
and ENABLE2K (Alan Beale). Data from the Corpus of Contemporary American English (COCA) was also used. The affix
file (Geoff Kuenning's BSD license) is not part of the pack.

## wordfreq 3.2 (word frequencies)

The ranks of the words come from `wordfreq` (Robyn Speer, <https://github.com/rspeer/wordfreq>); its data files are
under CC BY-SA 4.0, its code under Apache-2.0 (the code is not part of the pack). `wordfreq` contains data
extracted from Google Books Ngrams (<http://books.google.com/ngrams>; acknowledgement of the Google Books Ngram
Viewer and a link to it are asked for) and data derived from the Leeds Internet Corpus
(<http://corpus.leeds.ac.uk/list.html>), Wikipedia (<http://www.wikipedia.org>), ParaCrawl (<https://paracrawl.eu>),
OPUS OpenSubtitles 2018 (<http://opus.nlpl.eu/OpenSubtitles.php>; the data originates from the OpenSubtitles project,
<http://www.opensubtitles.org/>, and is used with attribution to it) and the SUBTLEX word lists (Marc Brysbaert et
al., <http://crr.ugent.be/programs-data/subtitle-frequencies>; SUBTLEX is freely available data), and
statistics of words on Twitter (no text of Twitter is in the pack).

## Other sources

- Tatoeba: <https://tatoeba.org>, CC BY 2.0 FR (part of the sentences CC0). Contributors: see `meta.ref` of a case.
- Stack Exchange: <https://archive.org/details/stackexchange>, CC BY-SA by post: `attribution-se.tsv`.
- Wikipedia, Lists of common misspellings / For machines: CC BY-SA 4.0, editors of the English Wikipedia.
- GeoNames: <https://www.geonames.org>, CC BY 4.0.
- Wikidata: CC0 1.0.
- tldr-pages: <https://github.com/tldr-pages/tldr>, CC BY 4.0, "tldr-pages contributors".

## Texts of the licenses

- CC BY 2.0 FR: <https://creativecommons.org/licenses/by/2.0/fr/>
- CC BY 4.0: <https://creativecommons.org/licenses/by/4.0/>
- CC BY-SA 3.0: <https://creativecommons.org/licenses/by-sa/3.0/>
- CC BY-SA 4.0: <https://creativecommons.org/licenses/by-sa/4.0/> (the text of 4.0 is also in `LICENSE`)
- CC0 1.0: <https://creativecommons.org/publicdomain/zero/1.0/>
- Apache-2.0 (the code of wordfreq, not in the pack): <https://www.apache.org/licenses/LICENSE-2.0>
