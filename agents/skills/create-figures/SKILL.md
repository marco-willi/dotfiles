---
name: create-figures
description: >-
  Create Python figures following project conventions. Invoke when the user asks to plot,
  visualize, or create a figure in Python — whether in a notebook or a script. Trigger on
  phrases like "plot X", "visualize Y", "create a figure", "show a chart", or "add a plot".
metadata:
  domain: data
---

# Create Figures Skill

> **Invoke when:** User asks to plot, visualize, or create any figure in Python.

## General conventions

- Use `x` (ASCII letter) for dimensions in comments and strings, not the Unicode `×` character.
  - Good: `# image size: 224x224`, `# grid: 3x3`
  - Bad: `# image size: 224×224`

## Library preference

- Use **seaborn** by default for static figures.
- Use **plotly** for interactive figures.
- Fall back to raw matplotlib only when seaborn/plotly cannot express what is needed.

## Suppressing cell output

Plot method calls return objects that Jupyter prints inline, cluttering cell output.
Always assign their return value to `_`:

```python
# Good
_, = ax.plot(x, y, label="train")
_ = ax.set_title("Loss curve")
_ = ax.legend()

# Also fine for seaborn (returns Axes)
_ = sns.lineplot(data=df, x="epoch", y="loss", ax=ax)

# Bad — prints "<matplotlib.lines.Line2D object>" to output
ax.plot(x, y)
```

Apply this to **every** matplotlib or seaborn method call in a notebook cell:
- `ax.plot`, `ax.scatter`, `ax.bar`, `ax.hist`, `ax.imshow`
- `ax.set_title`, `ax.set_xlabel`, `ax.set_ylabel`, `ax.axis`, `ax.text`, `ax.bar_label`, `ax.legend`
- `plt.suptitle`, `plt.tight_layout`, `plt.subplots`
- `sns.histplot`, `sns.barplot`, `sns.scatterplot`, etc.

> **Critical:** Even methods that return `None` (like `plt.tight_layout()`, `plt.show()`, `ax.axis("off")`) still print `None` to the output. Always assign to `_`.

## Inline display in notebooks

Always end a figure cell with a bare `fig` or `plt.show()` so the figure renders inline:

```python
fig, ax = plt.subplots()
_ = sns.histplot(data=df, x="value", ax=ax)
plt.show()
```

## Saving figures

**Only save when the user explicitly asks.**

When saving, use the path `<notebook-dir>/<notebook-name>/<figure description>.png`:

```python
# Notebook: notebooks/03-mw-player-analysis.ipynb
# Figure description: "score distribution"
fig.savefig("notebooks/03-mw-player-analysis/score-distribution.png", dpi=150, bbox_inches="tight")
```

- Derive the save directory from the notebook's filename (same name, no extension).
- Use lowercase kebab-case for the figure description part of the filename.
- Create the directory if it doesn't exist: `Path("notebooks/03-mw-player-analysis").mkdir(parents=True, exist_ok=True)`
- Always pass `bbox_inches="tight"` to avoid clipped labels.

## Before submitting any notebook with figures

**Checklist:**

1. [ ] Review each code cell with plots
2. [ ] Verify every line calling `plt.*`, `ax.*`, `sns.*`, or `fig.*` is assigned to `_`
3. [ ] Check that each figure cell ends with a bare `fig` or `plt.show()` for inline display

**Common misses:**
- `plt.tight_layout()` → should be `_ = plt.tight_layout()`
- `ax.set_title("Title")` → should be `_ = ax.set_title("Title")`
- `ax.axis("off")` → should be `_ = ax.axis("off")`
- `sns.histplot(...)` → should be `_ = sns.histplot(...)`

## Typical figure cell pattern

```python
fig, ax = plt.subplots(figsize=(8, 4))

_ = sns.lineplot(data=df, x="epoch", y="loss", hue="split", ax=ax)
_ = ax.set_title("Training vs. Validation Loss")
_ = ax.set_xlabel("Epoch")
_ = ax.set_ylabel("Loss")
_ = ax.legend()

plt.show()
```
