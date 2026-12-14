defmodule Appsignal.FakeTimer do
  @moduledoc """
  Records the timers `Appsignal.OpenTelemetry.Keeper` sets instead of setting
  them, so that a test fires them.

  With `:keeper_timer_scale` set in the `:appsignal` application environment,
  it sets real timers instead, for that many times shorter delays, so that the
  chaos tests in test/chaos see the keeper retry within seconds.
  """
  use Agent

  def start_link(_opts \\ nil) do
    Agent.start_link(fn -> [] end, name: __MODULE__)
  end

  def send_after(pid, message, delay) do
    case Application.get_env(:appsignal, :keeper_timer_scale) do
      nil ->
        Agent.update(__MODULE__, &[{pid, message, delay} | &1])
        make_ref()

      scale ->
        Process.send_after(pid, message, div(delay, scale))
    end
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

  defp tag(message), do: elem(message, 0)
end
