defmodule Appsignal.OpenTelemetry.AttributesTest do
  use ExUnit.Case, async: true
  alias Appsignal.OpenTelemetry.Attributes

  test "keeps string keys and turns other keys into strings" do
    assert Attributes.format(%{"string" => 1, :atom => 2, 3 => 3, {:tuple} => 4}) == %{
             "string" => 1,
             "atom" => 2,
             "3" => 3,
             "{:tuple}" => 4
           }
  end

  test "keeps the values OpenTelemetry accepts" do
    tags = %{string: "value", integer: 42, float: 1.5, true: true, false: false}

    assert Attributes.format(tags) == %{
             "string" => "value",
             "integer" => 42,
             "float" => 1.5,
             "true" => true,
             "false" => false
           }
  end

  test "turns atoms into strings, and nil into an empty string" do
    assert Attributes.format(%{atom: :value, none: nil}) == %{"atom" => "value", "none" => ""}
  end

  test "inspects integers beyond 64 bits and other values" do
    tags = %{big: 9_223_372_036_854_775_808, small: -9_223_372_036_854_775_809, map: %{a: 1}}

    assert Attributes.format(tags) == %{
             "big" => "9223372036854775808",
             "small" => "-9223372036854775809",
             "map" => "%{a: 1}"
           }
  end

  test "replaces bytes that are not UTF-8 in keys and values" do
    assert Attributes.format(%{<<"key", 0xFF>> => <<"value", 0xFF>>}) == %{
             "key�" => "value�"
           }
  end

  test "keeps the 64-bit integer bounds" do
    tags = %{max: 9_223_372_036_854_775_807, min: -9_223_372_036_854_775_808}

    assert Attributes.format(tags) == %{
             "max" => 9_223_372_036_854_775_807,
             "min" => -9_223_372_036_854_775_808
           }
  end
end
