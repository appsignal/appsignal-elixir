if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule AppsignalTest.Collector do
    @moduledoc """
    What AppsignalTest.HTTPServer received as an AppSignal collector, decoded
    with the protobuf modules opentelemetry_exporter ships.
    """

    alias AppsignalTest.HTTPServer

    @doc "The trace export requests received so far, oldest first."
    def exports do
      for %{method: "POST", path: "/v1/traces", body: body} <- HTTPServer.requests() do
        :opentelemetry_exporter_trace_service_pb.decode_msg(body, :export_trace_service_request)
      end
    end

    @doc "The names of the spans in `exports`."
    def spans(exports) do
      for %{resource_spans: resource_spans} <- exports,
          %{scope_spans: scope_spans} <- resource_spans,
          %{spans: spans} <- scope_spans,
          span <- spans,
          do: span.name
    end

    @doc "The attributes of the first resource in `exports`, by key."
    def resource(exports) do
      [%{resource_spans: [%{resource: %{attributes: attributes}} | _]} | _] = exports
      Map.new(attributes, fn %{key: key, value: %{value: {_type, value}}} -> {key, value} end)
    end
  end
end
