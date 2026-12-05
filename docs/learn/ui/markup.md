# Markup

Describe a simple interface declaratively.

Save an example as `menu.ui` and set `[game].ui = "menu.ui"` in the current runtime manifest:

```xml
<ui-document>
  <panel id="menu">
    <label text="My Game" />
    <button id="play" action="game.play" text="Play" />
  </panel>
</ui-document>
```
The frontend parses a small HTML-like subset into UiTree. Supported basic attributes include `id`, `text`, `action`. It is not browser HTML/CSS/JavaScript. Advanced aliases may become generic nodes rather than specialized widgets. Use the runtime UI example for working interaction patterns.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [packages/ui/markup/src/ui_markup.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/ui/markup/src/ui_markup.zig)
- [apps/runtime/src/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/main.zig)
