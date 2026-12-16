# Sidebery: two-line tab titles

1. In **Sidebery Settings → Tabs**, set **Max count of title lines** to **2**.
2. In **Sidebery Settings → Styles Editor**, replace any old multiline-title snippet with the CSS below. Paste it into Sidebery's editor, separate from Firefox's `userChrome.css`.

This keeps regular tabs at 36 px even when the title fits on one line. The title and favicon are vertically centered, and both lines clear the favicon and audio button.

```css
#root {
  --tabs-padding: 2px;
  --tabs-title-line-height: 14px;
  --tabs-title-padding-top: 2px;
  --tabs-title-padding-bottom: 2px;
}

#root .TabList > .Tab[data-pin="false"] > .body {
  min-height: 36px;
  display: flex;
  align-items: center;
}

#root .TabList > .Tab[data-pin="false"] > .body > .main-row > .fav {
  top: calc(50% - 8px);
  margin-block: 0;
}

#root .TabList > .Tab[data-pin="false"] .title {
  font-size: .8rem;
  text-indent: 0;
  padding-left: calc(var(--tabs-title-indent) + var(--tabs-fav-margin));
}

#root .TabList > .Tab[data-pin="false"]:is(
  [data-audible="true"],
  [data-muted="true"],
  [data-paused="true"]
) .title {
  padding-left: calc(var(--tabs-title-indent-audio) + var(--tabs-fav-margin));
}
```

[Sidebery 5.7.0](https://github.com/mbnuqw/sidebery/releases/tag/v5.7.0) added built-in multiline titles and removed `--tabs-height`, the variable used by the old [wiki snippet](https://github.com/mbnuqw/sidebery/wiki/Sidebery-Styles-Snippets#tabs-multiline-titles).
