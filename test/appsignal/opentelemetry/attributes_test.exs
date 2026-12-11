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

  describe "log/1" do
    test "keeps string keys and turns other keys into strings" do
      assert Attributes.log(%{"string" => "a", :atom => "b", 3 => "c", {:tuple} => "d"}) == %{
               "string" => "a",
               "atom" => "b",
               "3" => "c",
               "{:tuple}" => "d"
             }
    end

    test "leaves out a value with an empty key" do
      assert Attributes.log(%{"" => "value", :"" => "value", key: "value"}) == %{
               "key" => "value"
             }
    end

    test "keeps strings, booleans, floats and 64-bit integers" do
      metadata = %{
        string: "value",
        true: true,
        false: false,
        float: 1.5,
        max: 9_223_372_036_854_775_807,
        min: -9_223_372_036_854_775_808
      }

      assert Attributes.log(metadata) == %{
               "string" => "value",
               "true" => true,
               "false" => false,
               "float" => 1.5,
               "max" => 9_223_372_036_854_775_807,
               "min" => -9_223_372_036_854_775_808
             }
    end

    test "turns integers beyond 64 bits into their digits" do
      metadata = %{big: 9_223_372_036_854_775_808, small: -9_223_372_036_854_775_809}

      assert Attributes.log(metadata) == %{
               "big" => "9223372036854775808",
               "small" => "-9223372036854775809"
             }
    end

    test "leaves out nil values and turns other atoms into strings" do
      assert Attributes.log(%{none: nil, atom: :value, module: Logger}) == %{
               "atom" => "value",
               "module" => "Elixir.Logger"
             }
    end

    test "turns maps into maps of attributes" do
      metadata = %{user: %{:id => 1, "name" => <<"name", 0xFF>>, none: nil, tags: [:a]}}

      assert Attributes.log(metadata) == %{
               "user" => %{"id" => 1, "name" => "name�", "tags" => "[:a]"}
             }
    end

    test "inspects lists, tuples, structs and other values" do
      pid = self()

      metadata = %{
        list: ["a", "b"],
        charlist: ~c"abc",
        keyword: [a: 1],
        tuple: {Logger, :info, 2},
        date: ~D[2026-12-11],
        pid: pid
      }

      assert Attributes.log(metadata) == %{
               "list" => ~s(["a", "b"]),
               "charlist" => inspect(~c"abc"),
               "keyword" => "[a: 1]",
               "tuple" => "{Logger, :info, 2}",
               "date" => "~D[2026-12-11]",
               "pid" => inspect(pid)
             }
    end

    test "replaces bytes that are not UTF-8 in keys and values" do
      assert Attributes.log(%{<<"key", 0xFF>> => <<"value", 0xFF>>}) == %{
               "key�" => "value�"
             }
    end
  end
end
