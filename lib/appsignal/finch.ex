defmodule Appsignal.Finch do
  @tracer Application.compile_env(:appsignal, :appsignal_tracer, Appsignal.Tracer)
  @span Application.compile_env(:appsignal, :appsignal_span, Appsignal.Span)
  @spans_key {__MODULE__, :spans}

  @moduledoc false

  def attach do
    for {event, fun} <- handlers() do
      detach = :telemetry.detach({__MODULE__, event})
      attach = :telemetry.attach({__MODULE__, event}, event, fun, :ok)

      case {detach, attach} do
        {:ok, :ok} ->
          _ = Appsignal.IntegrationLogger.debug("Appsignal.Finch reattached to #{inspect(event)}")

          :ok

        {{:error, :not_found}, :ok} ->
          _ = Appsignal.IntegrationLogger.debug("Appsignal.Finch attached to #{inspect(event)}")

          :ok

        {_, {:error, _} = error} ->
          Appsignal.IntegrationLogger.warn(
            "Appsignal.Finch not attached to #{inspect(event)}: #{inspect(error)}"
          )

          error
      end
    end
  end

  def detach do
    for event <- Map.keys(handlers()), do: :telemetry.detach({__MODULE__, event})
  end

  defp handlers do
    %{
      [:finch, :request, :start] => &__MODULE__.finch_request_start/4,
      [:finch, :request, :stop] => &__MODULE__.finch_request_stop/4,
      [:finch, :request, :exception] => &__MODULE__.finch_request_stop/4
    }
  end

  def finch_request_start(
        _event,
        _measurements,
        %{name: name, request: request},
        _config
      ) do
    if !has_prefix(name, "AppsignalFinch") do
      do_finch_request_start(@tracer.current_span(), name, request)
    end
  end

  def finch_request_start(_event, _measurements, _metadata, _config) do
    # In Finch versions 0.11 and below, the `request` events for `start` and
    # `stop` (but not `exception`) are also emitted, but the events' meaning is
    # different, and the metadata object provided does not contain a `request`
    # key.
    # The implementations of the event handling functions above this perform
    # pattern matching on the presence of the `request` key, as a way to
    # check that the event shape is correct, meaning that the event is from
    # Finch version 0.12 or above.
    # The nil-returning catch-all implementations of these functions exist to
    # catch events emitted by Finch versions below 0.12 and do nothing,
    # ensuring that a `FunctionClauseError` is not raised.

    nil
  end

  defp do_finch_request_start(nil, _name, _request) do
    Process.put(@spans_key, [nil | Process.get(@spans_key, [])])
    nil
  end

  defp do_finch_request_start(parent, _name, request) do
    uri = %URI{scheme: Atom.to_string(request.scheme), host: request.host, port: request.port}

    span =
      "http_request"
      |> @tracer.create_span(parent)
      |> @span.set_name("#{request.method} #{uri}")
      |> @span.set_attribute("appsignal:category", "request.finch")

    Process.put(@spans_key, [span | Process.get(@spans_key, [])])
    span
  end

  def finch_request_stop(_event, _measurements, %{name: name, request: _request}, _config) do
    if !has_prefix(name, "AppsignalFinch") do
      case Process.get(@spans_key, []) do
        [nil | rest] ->
          Process.put(@spans_key, rest)
          :ok

        [span | rest] ->
          Process.put(@spans_key, rest)
          @tracer.close_span(span)

        [] ->
          if span = @tracer.current_span() do
            @tracer.close_span(span)
          end
      end
    end
  end

  def finch_request_stop(_event, _measurements, _metadata, _config) do
    nil
  end

  defp has_prefix(name, prefix) when is_atom(name) do
    atom_string = Atom.to_string(name)

    if String.starts_with?(atom_string, "Elixir.") do
      module_name = String.replace_prefix(atom_string, "Elixir.", "")
      String.starts_with?(module_name, prefix)
    else
      String.starts_with?(atom_string, prefix)
    end
  end

  defp has_prefix(name, prefix) when is_binary(name) do
    name
    |> String.starts_with?(prefix)
  end
end
