defmodule Appsignal.Logs.OpenTelemetry.Exporter do
  @moduledoc false

  @opentelemetry [
    :httpc,
    :inets,
    :opentelemetry_exporter_logs_service_pb,
    :otel_exporter_otlp,
    :otel_otlp_common,
    :otel_resource,
    :otel_resource_detector
  ]
  @compile {:no_warn_undefined, Enum.reject(@opentelemetry, &Code.ensure_loaded?/1)}

  alias Appsignal.OpenTelemetry.Resource

  @version Mix.Project.config()[:version]

  @functions [
    {:otel_exporter_otlp, :init, 1},
    {:otel_otlp_common, :to_attributes, 1},
    {:opentelemetry_exporter_logs_service_pb, :encode_msg, 2},
    {:otel_resource, :attributes, 1},
    {:otel_resource, :schema_url, 1}
  ]

  # OTEL_EXPORTER_OTLP_TIMEOUT's default. httpc waits forever without one.
  @timeout 10_000

  @detector_timeout 1_000

  @type config :: %{endpoint: String.t(), options: map(), attributes: map()}

  @type t :: %{
          address: charlist(),
          headers: [{charlist(), charlist()}],
          compression: atom(),
          ssl_options: list(),
          profile: atom(),
          attributes: map()
        }

  @doc """
  The functions of the OpenTelemetry packages that sending log lines calls,
  which are not part of their public API, and that the installed packages
  lack.
  """
  @spec missing() :: [{module(), atom(), arity()}]
  def missing do
    Enum.reject(@functions, fn {module, function, arity} ->
      Code.ensure_loaded?(module) and function_exported?(module, function, arity)
    end)
  end

  @spec init(config()) :: {:ok, t()} | {:error, :invalid_endpoint}
  def init(%{endpoint: endpoint, options: options, attributes: attributes}) do
    url = String.trim_trailing(endpoint, "/") <> "/v1/logs"
    options = Map.merge(options, %{endpoints: [url], protocol: :http_protobuf})

    case :otel_exporter_otlp.init(options) do
      {:ok, %{endpoints: [parsed | _]} = state} ->
        %{scheme: scheme, host: host, port: port, path: path, ssl_options: ssl_options} = parsed

        {:ok,
         %{
           address: :uri_string.normalize(%{scheme: scheme, host: host, port: port, path: path}),
           headers: state.headers,
           compression: state.compression,
           ssl_options: ssl_options,
           profile: state.httpc_profile,
           attributes: attributes
         }}

      {:ok, %{endpoints: [], httpc_profile: profile}} ->
        stop_profile(profile)
        {:error, :invalid_endpoint}
    end
  end

  @spec stop(t()) :: :ok
  def stop(%{profile: profile}), do: stop_profile(profile)

  defp stop_profile(profile) do
    _ = :inets.stop(:httpc, profile)
    :ok
  end

  @spec export(t(), [map()]) :: :ok | {:error, term()}
  def export(exporter, records) do
    request = %{
      resource_logs: [
        Map.merge(resource(exporter.attributes), %{
          scope_logs: [
            %{scope: %{name: "appsignal-logger", version: @version}, log_records: records}
          ]
        })
      ]
    }

    body =
      :opentelemetry_exporter_logs_service_pb.encode_msg(request, :export_logs_service_request)

    post(exporter, body)
  end

  defp post(exporter, body) do
    {headers, body} =
      case exporter.compression do
        :gzip -> {[{~c"content-encoding", ~c"gzip"} | exporter.headers], :zlib.gzip(body)}
        _ -> {exporter.headers, body}
      end

    request = {exporter.address, headers, ~c"application/x-protobuf", body}
    options = [timeout: @timeout, ssl: exporter.ssl_options]

    case :httpc.request(:post, request, options, [], exporter.profile) do
      {:ok, {{_version, status, _reason}, _headers, _body}} when status in 200..202 -> :ok
      {:ok, {{_version, status, _reason}, _headers, _body}} -> {:error, {:status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  # The trace SDK detects part of the resource, which its detector returns
  # only while the SDK runs. Without it, this returns an empty resource, and the
  # log lines carry AppSignal's attributes alone.
  defp resource(attributes) do
    resource = Resource.merge(attributes, :otel_resource_detector.get_resource(@detector_timeout))
    attributes = :otel_otlp_common.to_attributes(:otel_resource.attributes(resource))
    proto = %{resource: %{attributes: attributes, dropped_attributes_count: 0}}

    case :otel_resource.schema_url(resource) do
      :undefined -> proto
      schema_url -> Map.put(proto, :schema_url, schema_url)
    end
  end
end
