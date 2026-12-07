---
name: duckdb-python
description: >-
  Use DuckDB through its Python API (`import duckdb`) instead of the CLI: connections, SQL and
  the relational API, reading CSV/Parquet, pandas/Arrow/Polars interop, writing Parquet, and
  porting pandas code to DuckDB. Invoke when the user wants DuckDB in Python code or a notebook,
  asks to "port to duckdb", "use duckdb instead of pandas", or mentions `duckdb.sql`/`duckdb.connect`.
  For the CLI or doc search use the `duckdb-skills:*` skills instead.
metadata:
  domain: data
---

# DuckDB Python API

> The `duckdb-skills:*` skills target the **CLI**. This skill covers the **Python client**.
> Docs: https://duckdb.org/docs/current/clients/python/overview (sub-pages: `data_ingestion`,
> `conversion`, `relational_api`, `dbapi`, `function`, `known_issues`, `reference`).
> SQL function/syntax questions are client-independent; use `/duckdb-skills:duckdb-docs` for them
> (its search can be run via the Python package too: `INSTALL httpfs; INSTALL fts;` then the same SQL).

Check the project dependency first (`uv add duckdb` if missing) and use `uv run python`.

## Connections

```python
con = duckdb.connect()                   # in-memory, preferred over the global default connection
con = duckdb.connect("file.db")          # persistent
with duckdb.connect("file.db") as con: ...   # closes automatically
duckdb.connect(config={"threads": 4})
```

- `duckdb.sql(...)` uses a shared global in-memory DB and is **not thread-safe**; use one connection per thread.
- `con.cursor()` is another handle on the same connection, not a new connection.

## Querying

- `con.sql(q)` returns a lazy **Relation** (nothing runs until you fetch, show, or write).
  Relations can be referenced **by Python variable name** inside later SQL: `con.sql("SELECT * FROM rel")`.
- `con.execute(q, params)` runs eagerly and supports parameters (`?` / `$name`). Parameters in
  `sql()` are markedly slower; use `execute()` for parameterised queries.
- Statements that are not queries (`CREATE VIEW`, `INSTALL`) can go through `con.sql` or `con.execute`.

```python
rel = con.sql("SELECT * FROM read_csv('a.csv')")
rel.columns; rel.types; rel.shape; rel.describe(); rel.limit(5)
rel.fetchall(); rel.fetchone(); rel.df(); rel.pl(); rel.arrow(); rel.fetchnumpy()
rel.show()
```

Last expression of a notebook cell renders a Relation as a table (limit large ones first).
`rel.sum("col")`, `rel.count("col")` etc. return relations; `.fetchone()[0]` gives the scalar.

## Relational API (chainable, all lazy)

`filter`, `project`/`select`, `aggregate(expr, group_expr)`, `order`, `limit(n, offset=)`,
`join(other, condition, how=)`, `union`, `except_`, `intersect`, `distinct`, `create_view(name)`,
`to_table(name)`, `sql_query()`. Mixing with plain SQL strings is fine and often clearer.

## Reading and writing files

```python
con.read_csv("x.csv"); con.read_parquet("dir/*.parquet"); con.read_json("x.json")
con.sql("SELECT * FROM 'x.csv'")
rel.to_parquet("out.parquet")      # also write_parquet; takes a **str**, convert Path with str()
rel.write_csv("out.csv")
con.sql("COPY (SELECT ...) TO 'out.parquet' (FORMAT parquet)")
```

`read_csv` options: `dtype=`, `header=`, `sep=`, `dateformat=`, `all_varchar=`. Prefer casting in SQL.
Paths in f-string SQL must be `str(path)`/quoted; a `pathlib.Path` formats fine inside `'{path}'`.

## DataFrame interop

- Replacement scans: pandas / Polars / Arrow objects are queryable by variable name,
  but only variables visible at the `sql()`/`execute()` call site. Otherwise
  `con.register("name", obj)`.
- `con.execute("CREATE TABLE t AS SELECT * FROM df")`, `INSERT INTO t SELECT * FROM df`.
- Large results: stream via `rel.fetch_arrow_reader(batch_size)` / `fetch_df_chunk()` instead of `.df()`.
- Python -> DuckDB types: `None`->NULL, `str`->VARCHAR, tz-aware datetime->TIMESTAMPTZ, list->LIST,
  dict->STRUCT/MAP, int->BIGINT.

## Porting pandas steps to DuckDB (patterns that worked)

| pandas | DuckDB SQL |
|---|---|
| `.astype({"c": str})` | `SELECT * REPLACE (c::VARCHAR AS c) FROM ...` |
| `.astype(bool)` on 0/1 | `c::BOOLEAN` |
| `pd.to_datetime(c, format="%Y%m%d")` | `strptime(c::VARCHAR, '%Y%m%d')::DATE` |
| `pd.to_datetime(ms, unit="ms") + Timedelta(hours=8)` | `epoch_ms(ms) + INTERVAL 8 HOUR` (UTC-naive TIMESTAMP) |
| `.replace({c: {-124: pd.NA}})` | `NULLIF(c, -124)` |
| `df[c].nunique()` | `count(DISTINCT c)` (ignores NULL, like pandas) |
| `pd.concat([a, b])` | `a.union(b)` (relations) or `UNION ALL BY NAME` |
| `df[df.date.between(a, b)]` | `WHERE date BETWEEN DATE 'a' AND DATE 'b'` (inclusive) |
| `df.to_parquet(p)` | `rel.to_parquet(str(p))` |
| `df.head()` | `rel.limit(5)` |
| `Int64` / nullable ints | `BIGINT` (NULL native) |
| `category` | `VARCHAR` or `ENUM`; DuckDB has no pandas-style category, so state the choice |
| float column cast to int | `c::BIGINT` rounds; verify values are integral first |

Tips:
- `SELECT * REPLACE (...)` keeps column order and avoids listing every column.
- Build repetitive casts from Python lists (`", ".join(f"{c}::BOOLEAN AS {c}" for c in cols)`).
- Do not mix a relation from one connection into another; keep one `con` per notebook.
- Parquet is DuckDB-native: prefer `read_parquet` views over loading into pandas.
- Verify a port by executing it and comparing counts / dtypes (`rel.types`) against the old output.

## Known issues

- `EXPLAIN` output has literal `\n`: use `print(rel.explain())`.
- In Jupyter, `DESCRIBE`/`SUMMARIZE` can return empty: wrap as `FROM (DESCRIBE tbl)`.
- Multithreaded numpy/pandas fetches can deadlock: `import numpy.core.multiarray` on the main thread first.
- Pandas `object` columns are type-sniffed from a sample (`pandas_analyze_sample`).
- Windows import crash ("DLL load failed"): install the latest MSVC redistributable.
