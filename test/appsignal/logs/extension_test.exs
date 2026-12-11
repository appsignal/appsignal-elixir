defmodule Appsignal.Logs.ExtensionTest do
  use ExUnit.Case
  alias Appsignal.Logs.Extension
  alias Appsignal.Test

  setup do
    start_supervised!(Test.Nif)
    :ok
  end

  test "sends the line to the extension with its severity and format" do
    assert Extension.log(:warning, "app", "message", %{key: "value"}, :logfmt) == :ok

    assert [{"app", 5, 1, "message", _metadata}] = Test.Nif.get!(:log)
  end

  test "sends an unknown level as info and an unknown format as autodetect" do
    Extension.log(:rhubarb, "app", "message", %{}, :yaml)

    assert [{"app", 3, 3, "message", _metadata}] = Test.Nif.get!(:log)
  end
end
