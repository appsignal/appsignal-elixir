defmodule Appsignal.Utils.HostnameTest do
  use ExUnit.Case
  import AppsignalTest.Utils, only: [with_config: 2]

  alias Appsignal.Utils.Hostname

  test "uses the configured hostname" do
    with_config(%{hostname: "configured-host"}, fn ->
      assert Hostname.hostname() == "configured-host"
    end)
  end

  test "falls back to the inet hostname when no hostname is configured" do
    with_config(%{hostname: nil}, fn ->
      assert Hostname.hostname() == "Bobs-MBP.example.com"
      assert Hostname.hostname() == "Bobs-MBP.example.com"
    end)
  end
end
