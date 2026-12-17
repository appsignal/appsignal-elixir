defmodule AppsignalTest.Chaos.Logs do
  @moduledoc """
  Summarizes a chaos case's log file from `since` on: each distinct line,
  with pids, references and long numbers replaced, how often it came and when
  it first came, in milliseconds since the harness started.
  """

  @shown 20

  def summarize(path, since \\ 0) do
    case File.read(path) do
      {:ok, contents} ->
        lines =
          contents
          |> String.split("\n", trim: true)
          |> Enum.map(&split/1)
          |> Enum.filter(fn {ms, _text} -> is_nil(ms) or ms >= since end)

        unique =
          lines
          |> Enum.with_index()
          |> Enum.map(fn {{ms, text}, index} -> {normalize(text), ms, index} end)
          |> Enum.group_by(&elem(&1, 0))
          |> Enum.map(fn {text, [{_, ms, index} | _] = all} ->
            %{line: String.slice(text, 0, 400), count: length(all), first_ms: ms, index: index}
          end)
          |> Enum.sort_by(& &1.index)
          |> Enum.map(&Map.delete(&1, :index))

        %{total: length(lines), distinct: length(unique), lines: Enum.take(unique, @shown)}

      {:error, _reason} ->
        %{total: 0, distinct: 0, lines: []}
    end
  end

  @doc """
  The first 40 lines of the log file at `path` that match `pattern`, as
  `%{ms:, line:}`, with the line cut at 300 characters.
  """
  def matching(path, pattern) do
    lines =
      case File.read(path) do
        {:ok, contents} -> String.split(contents, "\n", trim: true)
        {:error, _reason} -> []
      end

    lines
    |> Enum.map(&split/1)
    |> Enum.filter(fn {_ms, text} -> text =~ pattern end)
    |> Enum.take(40)
    |> Enum.map(fn {ms, text} -> %{ms: ms, line: String.slice(text, 0, 300)} end)
  end

  defp split(line) do
    case Integer.parse(line) do
      {ms, " " <> text} -> {ms, text}
      _ -> {nil, line}
    end
  end

  @doc "A log line with what differs between runs replaced."
  def normalize(text) do
    text
    |> String.replace(~r/#PID<[\d.]+>|<\d+\.\d+\.\d+>/, "<pid>")
    |> String.replace(~r/#Reference<[\d.]+>/, "<ref>")
    |> String.replace(~r/#Port<[\d.]+>/, "<port>")
    |> String.replace(~r/\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d/, "<time>")
    |> String.replace(~r/\b\d{4,}\b/, "N")
  end
end
