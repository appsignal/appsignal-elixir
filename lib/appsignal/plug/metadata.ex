defmodule Appsignal.Plug.Metadata do
  @moduledoc false
  unless Code.ensure_loaded?(Plug.Conn), do: @compile({:no_warn_undefined, Plug.Conn})

  def metadata(
        %{
          __struct__: Plug.Conn,
          req_headers: req_headers,
          host: host,
          method: method,
          request_path: request_path,
          port: port,
          status: status
        } = conn
      ) do
    request_id =
      conn
      |> Plug.Conn.get_resp_header("x-request-id")
      |> List.first()

    Map.merge(
      %{
        "host" => host,
        "method" => method,
        "request_path" => request_path,
        "port" => port,
        "request_id" => request_id,
        "status" => status
      },
      headers(req_headers)
    )
  end

  def name(%{__struct__: Plug.Conn, private: %{appsignal_name: appsignal_name}}) do
    appsignal_name
  end

  def name(%{
        __struct__: Plug.Conn,
        private: %{phoenix_action: action, phoenix_controller: controller}
      }) do
    "#{Appsignal.Utils.module_name(controller)}##{action}"
  end

  def name(%{__struct__: Plug.Conn, method: method, private: %{plug_route: {path, _fun}}}) do
    "#{method} #{path}"
  end

  def name(_conn) do
    nil
  end

  def category(%{__struct__: Plug.Conn, private: %{phoenix_endpoint: _}}) do
    "call.phoenix"
  end

  def category(_conn) do
    "call.plug"
  end

  def params(conn) do
    %{__struct__: Plug.Conn, params: params} = Plug.Conn.fetch_query_params(conn)
    params
  end

  def session(%{__struct__: Plug.Conn, private: %{plug_session: session}}) do
    session
  end

  def session(_conn) do
    %{}
  end

  defp headers(req_headers) do
    headers(req_headers, Appsignal.Config.request_headers(), %{})
  end

  defp headers([{key, value} | tail], allowlist, acc) do
    acc =
      case key in allowlist do
        true -> Map.put(acc, "req_headers.#{key}", value)
        false -> acc
      end

    headers(tail, allowlist, acc)
  end

  defp headers(_, _allowlist, acc) do
    acc
  end
end
