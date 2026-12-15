defmodule Appsignal.Broadway do
  @tracer Application.compile_env(:appsignal, :appsignal_tracer, Appsignal.Tracer)
  @span Application.compile_env(:appsignal, :appsignal_span, Appsignal.Span)

  import Appsignal.Utils, only: [module_name: 1]

  @moduledoc false

  def attach do
    if Appsignal.Dependencies.match?(:broadway, ">= 1.0.0"), do: attach_handlers(), else: []
  end

  def detach do
    Appsignal.Telemetry.detach(__MODULE__, Map.keys(handlers()))
  end

  defp attach_handlers do
    Appsignal.Telemetry.attach(__MODULE__, handlers())
  end

  defp handlers do
    %{
      [:broadway, :processor, :start] => &__MODULE__.broadway_processor_start/4,
      [:broadway, :processor, :stop] => &__MODULE__.broadway_processor_stop/4,
      [:broadway, :processor, :message, :start] => &__MODULE__.broadway_processor_message_start/4,
      [:broadway, :processor, :message, :stop] => &__MODULE__.broadway_processor_message_stop/4,
      [:broadway, :processor, :message, :exception] =>
        &__MODULE__.broadway_processor_message_exception/4
    }
  end

  def broadway_processor_start(event, _measurements, metadata, _config) do
    topology_name = topology_name(metadata[:topology_name])

    "broadway"
    |> @tracer.create_span()
    |> then(&Appsignal.Telemetry.put_span(event, metadata, &1))
    |> @span.set_name("#{topology_name}#prepare_messages")
    |> @span.set_attribute("appsignal:category", "processor.broadway")
    |> set_attribute("message_count", metadata[:messages], &length/1)
    |> set_attribute("processor", metadata[:name], &processor_name/1)
    |> set_attribute("producer", metadata[:producer], &producer_name/1)
    |> set_attribute("topology_name", topology_name)
  end

  defp producer_name({producer_module, _}), do: module_name(producer_module)
  defp producer_name(_), do: nil

  defp topology_name({:via, _module, {_registry, key}}), do: topology_name(key)
  defp topology_name(name), do: inspect(name)

  defp processor_name({:via, _module, {_registry, {_key, name}}}), do: processor_name(name)
  defp processor_name(name) when is_atom(name) or is_binary(name), do: module_name(name)
  defp processor_name(name), do: inspect(name)

  def broadway_processor_stop(event, _measurements, metadata, _config) do
    event
    |> Appsignal.Telemetry.take_span(metadata)
    |> set_attribute("failed_messages", metadata[:failed_messages], &length/1)
    |> set_attribute(
      "successful_messages_to_ack",
      metadata[:successful_messages_to_ack],
      &length/1
    )
    |> set_attribute(
      "successful_messages_to_forward",
      metadata[:successful_messages_to_forward],
      &length/1
    )
    |> @tracer.close_all()
  end

  def broadway_processor_message_start(event, _measurements, metadata, _config) do
    topology_name = topology_name(metadata[:topology_name])

    "broadway"
    |> @tracer.create_span()
    |> then(&Appsignal.Telemetry.put_span(event, metadata, &1))
    |> @span.set_name("#{topology_name}#handle_message")
    |> @span.set_attribute("appsignal:category", "processor_message.broadway")
    |> @span.set_sample_data("params", metadata[:message])
    |> set_attribute("processor", metadata[:name], &processor_name/1)
    |> set_attribute("producer", metadata[:producer], &producer_name/1)
    |> set_attribute("topology_name", topology_name)
  end

  def broadway_processor_message_stop(event, _measurements, metadata, _config) do
    event |> Appsignal.Telemetry.take_span(metadata) |> @tracer.close_all()
  end

  def broadway_processor_message_exception(event, _measurements, metadata, _config) do
    event
    |> Appsignal.Telemetry.take_span(metadata)
    |> @span.add_error(metadata[:kind], metadata[:reason], metadata[:stacktrace])
    |> @tracer.close_all()
  end

  defp set_attribute(span, key, value, fun \\ & &1)
  defp set_attribute(span, _key, nil, _fun), do: span
  defp set_attribute(span, key, value, fun), do: @span.set_attribute(span, key, fun.(value))
end
