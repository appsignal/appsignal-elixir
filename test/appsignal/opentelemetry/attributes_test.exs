defmodule Appsignal.OpenTelemetry.AttributesTest do
  use ExUnit.Case, async: true
  alias Appsignal.OpenTelemetry.Attributes

  describe "tags/1" do
    test "keeps string keys and turns other keys into strings" do
      assert Attributes.tags(%{"string" => "a", :atom => "b", 3 => "c", {:tuple} => "d"}) == %{
               "string" => "a",
               "atom" => "b",
               "3" => "c",
               "{:tuple}" => "d"
             }
    end

    test "leaves out a tag with an empty key" do
      assert Attributes.tags(%{"" => "value", nil => "value", key: "value"}) == %{
               "key" => "value"
             }
    end

    test "turns scalar values into strings" do
      tags = %{
        string: "value",
        atom: :value,
        none: nil,
        true: true,
        false: false,
        integer: 5,
        float: 1.5,
        whole_float: 1.0
      }

      assert Attributes.tags(tags) == %{
               "string" => "value",
               "atom" => "value",
               "none" => "",
               "true" => "true",
               "false" => "false",
               "integer" => "5",
               "float" => "1.5",
               "whole_float" => "1.0"
             }
    end

    test "turns integers beyond 64 bits into their digits" do
      tags = %{big: 9_223_372_036_854_775_808, small: -9_223_372_036_854_775_809}

      assert Attributes.tags(tags) == %{
               "big" => "9223372036854775808",
               "small" => "-9223372036854775809"
             }
    end

    test "leaves out tags with values that are not scalars" do
      tags = %{
        list: ["a", "b"],
        charlist: ~c"abc",
        map: %{a: 1},
        tuple: {:ok, 1},
        date: ~D[2026-12-11],
        pid: self(),
        key: "value"
      }

      assert Attributes.tags(tags) == %{"key" => "value"}
    end

    test "replaces bytes that are not UTF-8 in keys and values" do
      assert Attributes.tags(%{<<"key", 0xFF>> => <<"value", 0xFF>>}) == %{
               "key�" => "value�"
             }
    end
  end
end
