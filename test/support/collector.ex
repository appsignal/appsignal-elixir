if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule AppsignalTest.Collector do
    @moduledoc """
    What AppsignalTest.HTTPServer received as an AppSignal collector, decoded
    with the protobuf modules opentelemetry_exporter ships, for
    AppsignalTest.OTLP to read.
    """

    alias AppsignalTest.HTTPServer

    @doc "The trace export requests received so far, oldest first."
    def span_exports do
      for %{method: "POST", path: "/v1/traces", body: body} <- HTTPServer.requests() do
        :opentelemetry_exporter_trace_service_pb.decode_msg(body, :export_trace_service_request)
      end
    end

    @doc "The metric export requests received so far, oldest first."
    def metric_exports do
      for %{method: "POST", path: "/v1/metrics", body: body} <- HTTPServer.requests() do
        :opentelemetry_exporter_metrics_service_pb.decode_msg(
          body,
          :export_metrics_service_request
        )
      end
    end

    @doc "The log export requests received so far, oldest first."
    def log_exports do
      for %{method: "POST", path: "/v1/logs", body: body} <- HTTPServer.requests() do
        :opentelemetry_exporter_logs_service_pb.decode_msg(body, :export_logs_service_request)
      end
    end
  end
end
