# DO NOT EDIT
# This is a generated file by the `rake publish` family of tasks in the
# appsignal-agent repository.
# Modifications to this file will be overwritten with the next agent release.

defmodule Appsignal.Agent do
  def version, do: "0.37.9"

  def mirrors do
    [
      "https://d135dj0rjqvssy.cloudfront.net",
      "https://appsignal-agent-releases.global.ssl.fastly.net",
    ]
  end

  def triples do
    %{
      "x86_64-darwin" => %{
        checksum: "768cb44a0604a4e37524f8ec6b33afe45e3c62e604e80fc0bf6cc2924c32e61a",
        filename: "appsignal-x86_64-darwin-all-static.tar.gz"
      },
      "universal-darwin" => %{
        checksum: "768cb44a0604a4e37524f8ec6b33afe45e3c62e604e80fc0bf6cc2924c32e61a",
        filename: "appsignal-x86_64-darwin-all-static.tar.gz"
      },
      "aarch64-darwin" => %{
        checksum: "f0bcfaa630d33b51c76bb3cf7bba16df487d6098ae90bcc230ca3fadc9b597a9",
        filename: "appsignal-aarch64-darwin-all-static.tar.gz"
      },
      "arm64-darwin" => %{
        checksum: "f0bcfaa630d33b51c76bb3cf7bba16df487d6098ae90bcc230ca3fadc9b597a9",
        filename: "appsignal-aarch64-darwin-all-static.tar.gz"
      },
      "arm-darwin" => %{
        checksum: "f0bcfaa630d33b51c76bb3cf7bba16df487d6098ae90bcc230ca3fadc9b597a9",
        filename: "appsignal-aarch64-darwin-all-static.tar.gz"
      },
      "aarch64-linux" => %{
        checksum: "6046d9e13b3a806367b9b1c52c2ae5abf3239053974465fcd841dce22e658eb4",
        filename: "appsignal-aarch64-linux-all-static.tar.gz"
      },
      "i686-linux" => %{
        checksum: "139302874aae62d32119bbde870e7edecd56569e16ae8ed5f33138c629f2de29",
        filename: "appsignal-i686-linux-all-static.tar.gz"
      },
      "x86-linux" => %{
        checksum: "139302874aae62d32119bbde870e7edecd56569e16ae8ed5f33138c629f2de29",
        filename: "appsignal-i686-linux-all-static.tar.gz"
      },
      "x86_64-linux" => %{
        checksum: "b74444fd0d6bb6ad13352555dfc7e4dce5a1e75a714027777f134d8bfa8aecb3",
        filename: "appsignal-x86_64-linux-all-static.tar.gz"
      },
      "x86_64-linux-musl" => %{
        checksum: "6d60230baef74e1a661eb390dabbc840613a8c8fb558c17654c1104e30172c8e",
        filename: "appsignal-x86_64-linux-musl-all-static.tar.gz"
      },
      "aarch64-linux-musl" => %{
        checksum: "b6f1306832b2c0b29e3cc34d3a673b52295556f90ea02e840fe980d6c1cc9377",
        filename: "appsignal-aarch64-linux-musl-all-static.tar.gz"
      },
      "x86_64-freebsd" => %{
        checksum: "c75a5a1f801a4791020b531c181a3d9e4edb36bed9a07c855c29ffb58d9c22a6",
        filename: "appsignal-x86_64-freebsd-all-static.tar.gz"
      },
      "amd64-freebsd" => %{
        checksum: "c75a5a1f801a4791020b531c181a3d9e4edb36bed9a07c855c29ffb58d9c22a6",
        filename: "appsignal-x86_64-freebsd-all-static.tar.gz"
      },
    }
  end
end
