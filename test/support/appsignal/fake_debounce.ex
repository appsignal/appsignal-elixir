defmodule Appsignal.FakeDebounce do
  use Agent

  def start_link(_opts \\ nil) do
    Agent.start_link(
      # Since `nil` is a valid value for `last_transmission_milliseconds`,
      # we use `:never_called` to differentiate when the function has
      # never been called.
      fn ->
        %{
          last_transmission_milliseconds: :never_called,
          debounce: 20
        }
      end,
      name: __MODULE__
    )
  end

  def child_spec(opts \\ []) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, opts},
      type: :worker,
      restart: :permanent,
      shutdown: 500
    }
  end

  def schedule_transmission(last_transmission_milliseconds) do
    debounce =
      Agent.get_and_update(__MODULE__, fn state ->
        {state.debounce,
         %{state | last_transmission_milliseconds: last_transmission_milliseconds}}
      end)

    if debounce != :never do
      Process.send_after(self(), :transmit, debounce)
    end
  end

  @doc """
  Makes the check-in scheduler transmit the events it holds, as the timer of
  a scheduled transmission does. The scheduler handles it after the events
  the calling process scheduled before.
  """
  def transmit do
    send(Appsignal.CheckIn.Scheduler, :transmit)
    :ok
  end

  def last_transmission_milliseconds do
    Agent.get(__MODULE__, & &1.last_transmission_milliseconds)
  end

  @doc """
  Sets the milliseconds until a scheduled transmission, or `:never` to schedule
  none.
  """
  def set_debounce(debounce) do
    Agent.update(__MODULE__, fn state ->
      %{state | debounce: debounce}
    end)
  end
end
