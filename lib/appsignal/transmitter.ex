defmodule Appsignal.Transmitter do
  @moduledoc false

  require Logger

  def request_standalone(method, url, headers \\ [], body \\ "") do
    :application.ensure_all_started(:telemetry)

    http_client = Application.get_env(:appsignal, :http_client, Finch)
    name = :"AppsignalFinch_#{:erlang.unique_integer([:positive])}"
    {:ok, pid} = Finch.start_link(name: name, pools: %{default: pool_options(url)})

    try do
      method
      |> http_client.build(url, headers, body)
      |> http_client.request(name)
    after
      Process.exit(pid, :normal)
    end
  end

  @doc false
  def child_spec(_opts) do
    %{id: AppsignalFinch, start: {__MODULE__, :start_link, []}}
  end

  @doc false
  def start_link do
    opts = [name: AppsignalFinch, pools: %{default: pool_options()}]

    # When Finch's supervisor is killed, its children keep their names until
    # they stop, and `Appsignal.Supervisor` restarts Finch before they have.
    case start_finch(opts, System.monotonic_time(:millisecond) + 2_000) do
      {:error, reason} -> ignore_failed_start(reason)
      result -> result
    end
  catch
    kind, reason -> ignore_failed_start(Exception.normalize(kind, reason, __STACKTRACE__))
  end

  defp ignore_failed_start(reason) do
    Appsignal.IntegrationLogger.warn(
      "Failed to start AppSignal's internal HTTP client, so check-ins are not sent " <>
        "until AppSignal restarts: #{describe(reason)}"
    )

    :ignore
  end

  defp describe(exception) when is_exception(exception), do: Exception.message(exception)
  defp describe(reason), do: inspect(reason)

  defp start_finch(opts, deadline) do
    case Finch.start_link(opts) do
      {:error, reason} = error ->
        pid = already_started(reason)

        if pid && await_exit(pid, deadline) do
          start_finch(opts, deadline)
        else
          error
        end

      result ->
        result
    end
  end

  defp already_started({:already_started, pid}), do: pid

  defp already_started({:shutdown, {:failed_to_start_child, _, reason}}),
    do: already_started(reason)

  defp already_started(_reason), do: nil

  defp await_exit(pid, deadline) do
    ref = Process.monitor(pid)

    receive do
      {:DOWN, ^ref, :process, ^pid, _reason} -> true
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        Process.demonitor(ref, [:flush])
        false
    end
  end

  def request(method, url, headers \\ [], body \\ "") do
    http_client = Application.get_env(:appsignal, :http_client, Finch)

    method
    |> http_client.build(url, headers, body)
    |> http_client.request(AppsignalFinch)
  catch
    kind, reason -> {:error, Exception.normalize(kind, reason, __STACKTRACE__)}
  end

  @doc false
  def pool_options(url \\ nil) do
    if https?(url) do
      # Finch removes TLS options from the pools it starts for plain HTTP
      # origins, but keeps `customize_hostname_check`, which `gen_tcp`
      # rejects. Mint adds its own hostname check to HTTPS connections.
      case Keyword.delete(ssl_options(), :customize_hostname_check) do
        [] -> []
        ssl_opts -> [conn_opts: [transport_opts: ssl_opts]]
      end
    else
      []
    end
  end

  defp https?(nil), do: true
  defp https?(url), do: String.starts_with?(url, "https://")

  def transmit(url, payload_and_format \\ {nil, nil}, config \\ nil)

  def transmit(url, nil, config) do
    transmit(url, {nil, nil}, config)
  end

  def transmit(url, {payload, format}, config) do
    do_transmit(url, {payload, format}, config, false)
  end

  def transmit(url, nil, config, standalone) do
    transmit(url, {nil, nil}, config, standalone)
  end

  def transmit(url, {payload, format}, config, standalone) do
    do_transmit(url, {payload, format}, config, standalone)
  end

  def do_transmit(url, {payload, format}, config, standalone) do
    config = config || Appsignal.Config.config()

    params =
      URI.encode_query(%{
        api_key: config[:push_api_key],
        name: config[:name],
        environment: config[:env],
        hostname: config[:hostname]
      })

    url = "#{url}?#{params}"
    headers = [{"Content-Type", "application/json; charset=UTF-8"}]

    body = encode_body(payload, format)

    request_fun = if standalone, do: &request_standalone/4, else: &request/4
    request_fun.(:post, url, headers, body)
  end

  defp encode_body(nil, _), do: ""
  defp encode_body(payload, :json), do: Jason.encode!(payload)

  defp encode_body(payload, :ndjson) do
    payload
    |> Enum.map_join("\n", &Jason.encode!/1)
  end

  defp ssl_options do
    ca_file_path = Appsignal.Config.ca_file_path()

    result =
      case File.stat(ca_file_path) do
        {:ok, %{access: access}} when access in [:read, :read_write] ->
          {:ok,
           [
             verify: :verify_peer,
             cacertfile: ca_file_path
           ] ++ tls_options() ++ customize_hostname_check_or_verify_fun()}

        {:ok, %{access: access}} ->
          {:error, "File access is #{inspect(access)}"}

        {:error, reason} ->
          {:error, reason}
      end

    case result do
      {:ok, options} ->
        options

      {:error, message} ->
        unless ca_file_path == packaged_ca_file_path() do
          Logger.warning(
            "Ignoring non-existing or unreadable ca_file_path (#{ca_file_path}): #{inspect(message)}"
          )
        end

        []
    end
  end

  if System.otp_release() >= "23" do
    defp tls_options, do: [versions: :ssl.versions()[:supported]]
  else
    defp tls_options do
      [
        depth: 4,
        ciphers: ciphers(),
        honor_cipher_order: :undefined
      ]
    end

    # OTP 21+ is required for Elixir 1.11+, so we always use the new API
    defp ciphers, do: :ssl.cipher_suites(:default, :"tlsv1.2")
  end

  if System.otp_release() >= "21" do
    defp customize_hostname_check_or_verify_fun do
      [
        customize_hostname_check: [
          match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
        ]
      ]
    end
  else
    defp customize_hostname_check_or_verify_fun do
      [
        verify_fun:
          {fn
             _, :valid, state -> {:valid, state}
             _, :valid_peer, state -> {:valid, state}
             _, {:extension, _}, state -> {:unknown, state}
             _, reason, _ -> {:fail, reason}
           end, self()}
      ]
    end
  end

  defp packaged_ca_file_path do
    Path.join(:code.priv_dir(:appsignal), "cacert.pem")
  end
end
