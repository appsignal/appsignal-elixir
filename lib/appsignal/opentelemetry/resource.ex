defmodule Appsignal.OpenTelemetry.Resource do
  @moduledoc false

  require Record

  alias Appsignal.Config
  alias Appsignal.Utils.UTF8

  @opentelemetry [:otel_attributes, :otel_resource]
  @compile {:no_warn_undefined, Enum.reject(@opentelemetry, &Code.ensure_loaded?/1)}

  @version Mix.Project.config()[:version]

  # `otel_resource` builds a resource only through `create/2`, which drops
  # strings longer than 255 characters and joins a list of strings into one
  # string, and its `merge/2` cuts strings to 255 characters. So the resource
  # is built as the record that module defines.
  Record.defrecordp(:resource, schema_url: :undefined, attributes: nil)

  @doc """
  The attributes AppSignal sends its configuration to the collector in.
  """
  @spec build(map()) :: map()
  def build(config) do
    config
    |> attributes()
    |> Map.new(fn {key, value} -> {key, replace_invalid(value)} end)
  end

  @doc """
  The resource the SDK detected, with `attributes` from `build/1` added to it.
  An attribute in `attributes` replaces the detected one with the same key.
  """
  @spec merge(map(), tuple() | :undefined) :: tuple()
  def merge(attributes, detected) do
    attributes =
      case :otel_resource.attributes(detected) do
        :undefined ->
          attributes

        detected ->
          detected |> :otel_attributes.map() |> stringify_keys() |> Map.merge(attributes)
      end

    resource(
      schema_url: :otel_resource.schema_url(detected),
      attributes: :otel_attributes.new(attributes, map_size(attributes), :infinity)
    )
  end

  defp stringify_keys(attributes) do
    Map.new(attributes, fn {key, value} -> {to_string(key), value} end)
  end

  defp attributes(config) do
    [
      {"appsignal.config.name", string(config[:name])},
      {"appsignal.config.environment", string(config[:env])},
      {"appsignal.config.push_api_key", string(config[:push_api_key])},
      {"appsignal.config.revision", string(config[:revision]) || revision() || "unknown"},
      {"appsignal.config.app_path", app_path()},
      {"appsignal.config.otp_app", otp_app(config[:otp_app])},
      {"appsignal.config.otp_apps", otp_apps(config[:otp_apps])},
      {"appsignal.config.platform", platform()},
      {"appsignal.config.language_integration", "elixir-#{@version}"},
      {"service.name", string(config[:service_name]) || "app"},
      {"host.name", string(config[:hostname]) || hostname() || "unknown"},
      {"service.instance.id", instance_id()},
      {"process.pid", String.to_integer(System.pid())},
      {"appsignal.config.filter_attributes", list(config[:filter_attributes])},
      {"appsignal.config.filter_request_query_parameters", list(config[:filter_parameters])},
      {"appsignal.config.filter_request_payload", list(config[:filter_parameters])},
      {"appsignal.config.filter_function_parameters", list(config[:filter_parameters])},
      {"appsignal.config.filter_request_session_data", list(config[:filter_session_data])},
      {"appsignal.config.ignore_actions", list(config[:ignore_actions])},
      {"appsignal.config.ignore_errors", list(config[:ignore_errors])},
      {"appsignal.config.ignore_logs", list(config[:ignore_logs])},
      {"appsignal.config.ignore_namespaces", list(config[:ignore_namespaces])},
      {"appsignal.config.request_headers", header_names(config[:request_headers]) || {}},
      {"appsignal.config.response_headers", header_names(config[:response_headers]) || {}},
      {"appsignal.config.send_request_query_parameters", boolean(config[:send_params])},
      {"appsignal.config.send_request_payload", boolean(config[:send_params])},
      {"appsignal.config.send_function_parameters", boolean(config[:send_params])},
      {"appsignal.config.send_request_session_data", boolean(config[:send_session_data])}
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp replace_invalid(value) when is_binary(value), do: UTF8.replace_invalid(value)

  defp replace_invalid(value) when is_tuple(value) do
    value |> Tuple.to_list() |> Enum.map(&UTF8.replace_invalid/1) |> List.to_tuple()
  end

  defp replace_invalid(value), do: value

  defp string(value) do
    if blank?(value), do: nil, else: to_string(value)
  end

  # The exporter sends an empty list as a key-value list, which the collector
  # rejects, and a tuple as an array.
  defp list(value, fun \\ &to_string/1) do
    if blank?(value) do
      nil
    else
      value |> List.wrap() |> Enum.map(fun) |> List.to_tuple()
    end
  end

  defp header_names(value), do: list(value, &Config.normalize_header_name/1)

  defp otp_app(value) when is_atom(value) or is_binary(value), do: string(value)
  defp otp_app(_value), do: nil

  defp otp_apps(value) do
    case value |> List.wrap() |> Enum.map(&otp_app/1) |> Enum.reject(&is_nil/1) do
      [] -> nil
      names -> names |> Enum.uniq() |> List.to_tuple()
    end
  end

  defp boolean(value) do
    if blank?(value), do: nil, else: value == true
  end

  defp app_path do
    case File.cwd() do
      {:ok, path} -> path
      {:error, _} -> nil
    end
  end

  # The environment variables deployment platforms name the deployed revision
  # in, in the order the AppSignal agent reads them.
  @revision_variables ~w(
    HEROKU_BUILD_COMMIT HEROKU_SLUG_COMMIT RENDER_GIT_COMMIT KAMAL_VERSION CONTAINER_VERSION
  )

  defp revision do
    Enum.find_value(@revision_variables, &string(System.get_env(&1)))
  end

  defp hostname do
    {:ok, hostname} = :inet.gethostname()
    string(System.get_env("DYNO")) || string(List.to_string(hostname))
  end

  defp platform do
    cond do
      string(System.get_env("DOKKU_ROOT")) -> "dokku"
      string(System.get_env("DYNO")) -> "heroku"
      true -> nil
    end
  end

  # A version 4 UUID: random bits, with the version and variant fields set as
  # RFC 9562 lays them out.
  defp instance_id do
    <<random_a::48, _::4, random_b::12, _::2, random_c::62>> = :crypto.strong_rand_bytes(16)
    version = 4
    variant = 0b10
    uuid = <<random_a::48, version::4, random_b::12, variant::2, random_c::62>>

    <<a::binary-8, b::binary-4, c::binary-4, d::binary-4, e::binary-12>> =
      Base.encode16(uuid, case: :lower)

    Enum.join([a, b, c, d, e], "-")
  end

  defp blank?(nil), do: true
  defp blank?(value) when is_list(value), do: false
  defp blank?(value), do: value |> to_string() |> String.trim() == ""
end
