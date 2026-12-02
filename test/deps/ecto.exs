# Ecto needs Elixir 1.15 from 3.15.
ecto =
  case Version.match?(System.version(), "< 1.15.0") do
    true -> [{:ecto, "< 3.15.0"}]
    false -> []
  end

[
  {:ecto_sql, "~> 3.0"},
  {:ecto_sqlite3, "~> 0.10"}
] ++ ecto
