defmodule Appsignal.FakeTimer do
  @moduledoc """
  Records the timers `Appsignal.OpenTelemetry.Keeper` sets instead of setting
  them, so that a test fires them.
  """
  use Agent

  def start_link(_opts \\ nil) do
    Agent.start_link(fn -> [] end, name: __MODULE__)
  end

  def send_after(pid, message, delay) do
    Agent.update(__MODULE__, &[{pid, message, delay} | &1])
    make_ref()
  end

  @doc "The delays of the timers set with `tag`, oldest first, fired or not."
  def delays(tag) do
    __MODULE__
    |> Agent.get(& &1)
    |> Enum.filter(fn {_pid, message, _delay} -> tag(message) == tag end)
    |> Enum.map(fn {_pid, _message, delay} -> delay end)
    |> Enum.reverse()
  end

  @doc "Sends the message of the newest timer set with `tag`, as that timer would."
  def fire(tag) do
    {pid, message, _delay} =
      __MODULE__
      |> Agent.get(& &1)
      |> Enum.find(fn {_pid, message, _delay} -> tag(message) == tag end)

    send(pid, message)
    :ok
  end

  defp tag({tag, _ref}), do: tag
  defp tag(tag), do: tag
end
