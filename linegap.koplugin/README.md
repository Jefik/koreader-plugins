# linegap

KOReader plugin for Japanese text in [koreader-tategumi](https://github.com/m-tky/koreader-tategumi) with fonts that declare a line gap: normal column spacing in vertical text, and glyphs where they belong in ruby, table cells and upright runs in both directions.

## The problem

FreeType includes in a font's line height the `lineGap` the font declares, and crengine puts that whole gap above the glyphs. Many Japanese fonts declare a large one: DNP Shuei Mincho declares 1 em. In vertical text, where koreader-tategumi already widens the spacing, every column takes about twice the usual space. And wherever text sits in a box with its own line height, glyphs are drawn half the gap lower than CSS would put them: ruby floats away from its base, text in table cells sits low and gets clipped, and upright runs in vertical text (`text-combine-upright`) slide off the column centre.

## What it does

For a font that declares a line gap (others are left alone), it writes once a copy of the font files without the gap (in `cache/linegap`, about the size of the font) and uses it in place of the font. The copy does not show up in the font menu, and books keep the font name they had.

- Vertical text gets the column spacing koreader-tategumi gives a font without a gap.
- Horizontal text keeps the font's line spacing, as in stock KOReader.

The result matches a copy of the font with the gap removed, pixel for pixel. The bottom-menu line spacing keeps working, and line heights set by the book still apply.
