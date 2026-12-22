# MD013 link wrapping

See [the follow-up task](x.md). Verified 2026-11-04: `prove -lr t` and more words here
PASS.

An image ![alt text here](img.png "t") and [ref link][r] and <https://example.com/x> plus words.

A footnote reference[^1] in prose with plenty of extra words to go past eighty cols.

> Quoted [link text](target.md) paragraph with enough words to exceed the eighty limit.

Words words words words words words words words words words words words words
[x]: followed by enough plain words to push this continuation line past eighty cols

Text with [a link label that
spans lines](x.md) and more words to make this line exceed the limit of eighty cols

[r]: https://example.com/a/very/long/path/that/goes/on/and/on "A title that is long"
