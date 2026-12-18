defmodule Appsignal.Test.Nif do
  @behaviour Appsignal.NifBehaviour
  use Appsignal.Test.Wrapper
  alias Appsignal.Nif

  @defaults %{
    loaded?: true,
    running_in_container?: true,
    run_diagnose: false,
    diagnose: "%{}"
  }

  def update(pid_or_module, key, value) do
    Agent.update(pid_or_module, &Map.put(&1, key, value))
  end

  def loaded?, do: setting(:loaded?)
  def running_in_container?, do: setting(:running_in_container?)

  def diagnose do
    if setting(:run_diagnose) do
      Nif.diagnose()
    else
      setting(:diagnose)
    end
  end

  defp setting(key) do
    case get(key) do
      {:ok, value} -> value
      :error -> Map.fetch!(@defaults, key)
    end
  end

  def create_root_span(namespace) do
    add(:create_root_span, {namespace})
    created(Nif.create_root_span(namespace))
  end

  def create_root_span_with_timestamp(namespace, sec, nsec) do
    add(:create_root_span_with_timestamp, {namespace, sec, nsec})
    created(Nif.create_root_span_with_timestamp(namespace, sec, nsec))
  end

  def create_child_span(parent) do
    add(:create_child_span, {parent})
    created(Nif.create_child_span(parent))
  end

  def create_child_span_with_timestamp(parent, sec, nsec) do
    add(:create_child_span_with_timestamp, {parent, sec, nsec})
    created(Nif.create_child_span_with_timestamp(parent, sec, nsec))
  end

  def set_span_name(reference, name) do
    add(:set_span_name, {reference, name})
    Nif.set_span_name(reference, name)
  end

  def set_span_name_if_nil(reference, name) do
    add(:set_span_name_if_nil, {reference, name})
    Nif.set_span_name_if_nil(reference, name)
  end

  def set_span_namespace(reference, namespace) do
    add(:set_span_namespace, {reference, namespace})
    Nif.set_span_namespace(reference, namespace)
  end

  def add_span_error(reference, name, message, stacktrace) do
    add(:add_span_error, {reference, name, message, stacktrace})
    Nif.add_span_error(reference, name, message, stacktrace)
  end

  def set_span_attribute_string(span, key, value) do
    add(:set_span_attribute_string, {span, key, value})
    Nif.set_span_attribute_string(span, key, value)
  end

  def set_span_attribute_int(span, key, value) do
    add(:set_span_attribute_int, {span, key, value})
    Nif.set_span_attribute_int(span, key, value)
  end

  def set_span_attribute_bool(span, key, value) do
    add(:set_span_attribute_bool, {span, key, value})
    Nif.set_span_attribute_bool(span, key, value)
  end

  def set_span_attribute_double(span, key, value) do
    add(:set_span_attribute_double, {span, key, value})
    Nif.set_span_attribute_double(span, key, value)
  end

  def set_span_attribute_sql_string(span, key, value) do
    add(:set_span_attribute_sql_string, {span, key, value})
    Nif.set_span_attribute_sql_string(span, key, value)
  end

  def set_span_sample_data(span, key, value) do
    add(:set_span_sample_data, {span, key, value})
    Nif.set_span_sample_data(span, key, value)
  end

  def set_span_sample_data_if_nil(span, key, value) do
    add(:set_span_sample_data_if_nil, {span, key, value})
    Nif.set_span_sample_data_if_nil(span, key, value)
  end

  def close_span(reference) do
    add(:close_span, {reference})
    closing(reference)
    Nif.close_span(reference)
  end

  def close_span_with_timestamp(reference, sec, nsec) do
    add(:close_span_with_timestamp, {reference, sec, nsec})
    closing(reference)
    Nif.close_span_with_timestamp(reference, sec, nsec)
  end

  # When a span is closed, the extension flushes it to the agent and forgets
  # about it. In order to later assert against what the span's data was at the
  # time when it was closed, we need to ask the extension to dump the span as a
  # JSON right before it closes it.
  defp closing(reference) do
    {:ok, json} = Nif.span_to_json(reference)
    add(:closed_span, {reference, json})
  end

  defp created({:ok, reference} = result) do
    add(:span, reference)
    result
  end

  @doc """
  Records a log call as `{group, severity, format, message, metadata}`, with
  the metadata as `Appsignal.Nif._data_to_json/1` returns it, read before the
  call reaches the extension, which empties it.
  """
  def log(group, severity, format, message, metadata) do
    add(:log, {group, severity, format, message, Nif._data_to_json(metadata)})
    Nif.log(group, severity, format, message, metadata)
  end

  def set_gauge(key, value, tags) do
    record(:set_gauge, key, value, tags)
    Nif.set_gauge(key, value, tags)
  end

  def increment_counter(key, count, tags) do
    record(:increment_counter, key, count, tags)
    Nif.increment_counter(key, count, tags)
  end

  def add_distribution_value(key, value, tags) do
    record(:add_distribution_value, key, value, tags)
    Nif.add_distribution_value(key, value, tags)
  end

  @doc """
  The metric calls received so far, oldest first, as `{function, key, value,
  tags}`, with the tags as `Appsignal.Nif.data_to_json/1` returns them. They
  are read before the call reaches the extension, which empties them.
  """
  def metrics do
    case get(:metrics) do
      {:ok, calls} -> Enum.reverse(calls)
      :error -> []
    end
  end

  @doc "The metric calls received so far for the metric named `key`, as `metrics/0` returns them."
  def metrics(key), do: for({_function, ^key, _value, _tags} = call <- metrics(), do: call)

  @doc "Forgets the metric calls received so far."
  def clear_metrics, do: Agent.update(__MODULE__, &Map.delete(&1, :metrics))

  # The probes set gauges every few milliseconds, also while this double is
  # not running.
  defp record(function, key, value, tags) do
    add(:metrics, {function, key, value, Nif._data_to_json(tags)})
  catch
    :exit, _reason -> :ok
  end
end
