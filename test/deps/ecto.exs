[
  {:ecto_sql, "~> 3.0"},
  # ecto_sqlite3 0.26.0 cannot build joins with Ecto 3.15:
  # https://github.com/elixir-sqlite/ecto_sqlite3/issues/186
  {:ecto, "< 3.15.0"},
  {:ecto_sqlite3, "~> 0.10"}
]
