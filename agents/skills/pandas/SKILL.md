---
name: pandas
description: >-
  Write pandas code using method chaining (astype/assign) instead of step-by-step mutation.
  Invoke when writing, editing, or refactoring pandas code — loading, cleaning, or transforming
  a DataFrame in a notebook or script. Trigger on phrases like "load the csv", "clean this
  dataframe", "add a column", or "refactor this pandas code".
metadata:
  domain: data
---

# Pandas Skill

> **Invoke when:** Writing or editing any pandas code.

Build each DataFrame in one parenthesised method chain: read, cast types, then derive columns.

```python
df = (
    pd.read_csv(path)
    .astype(
        {
            "customer_id": str,
            "order_id": str,
            **{col: bool for col in FLAG_COLUMNS},
        }
    )
    .assign(
        order_date=lambda df: pd.to_datetime(df["order_date"], format="%Y%m%d"),
        total_eur=lambda df: df["price_eur"] * df["quantity"],
    )
)
```

- One method per line, leading dot, whole chain wrapped in parentheses.
- Plain dtype casts: `.astype({...})` with a dict.
- Parsed or derived columns: `.assign(col=lambda df: ...)`. The lambda parameter is always `df`.
- No `inplace=True`, no `df["col"] = ...` while building the frame.
- Further steps stay in the chain: `.query`, `.rename`, `.drop`, `.pipe`.
