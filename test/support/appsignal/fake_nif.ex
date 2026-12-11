defmodule Appsignal.FakeNif do
  @behaviour Appsignal.NifBehaviour
  use TestAgent, %{
    loaded?: true,
    running_in_container?: true,
    run_diagnose: false,
    diagnose: "%{}",
    metrics: []
  }

  def loaded?, do: get(__MODULE__, :loaded?)
  def running_in_container?, do: get(__MODULE__, :running_in_container?)

  def diagnose do
    if get(__MODULE__, :run_diagnose) do
      Appsignal.Nif.diagnose()
    else
      get(__MODULE__, :diagnose)
    end
  end

  def set_gauge(key, value, tags) do
    record(:set_gauge, key, value, tags)
    Appsignal.Nif.set_gauge(key, value, tags)
  end

  def increment_counter(key, count, tags) do
    record(:increment_counter, key, count, tags)
    Appsignal.Nif.increment_counter(key, count, tags)
  end

  def add_distribution_value(key, value, tags) do
    record(:add_distribution_value, key, value, tags)
    Appsignal.Nif.add_distribution_value(key, value, tags)
  end

  @doc """
  The metric calls received so far, oldest first, as `{function, key, value,
  tags}`, with the tags as `Appsignal.Nif.data_to_json/1` returns them. They
  are read before the call reaches the extension, which empties them.
  """
  def metrics, do: Enum.reverse(get(__MODULE__, :metrics))

  @doc "The metric calls received so far for the metric named `key`, as `metrics/0` returns them."
  def metrics(key), do: for({_function, ^key, _value, _tags} = call <- metrics(), do: call)

  defp record(function, key, value, tags) do
    call = {function, key, value, Appsignal.Nif._data_to_json(tags)}
    Agent.update(__MODULE__, &Map.update!(&1, :metrics, fn calls -> [call | calls] end))
  catch
    :exit, _reason -> :ok
  end
end
