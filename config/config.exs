import Config

if Mix.env() in [:bench, :test, :test_no_nif] do
  config :appsignal, appsignal_system: Appsignal.FakeSystem
  config :appsignal, appsignal_nif: Appsignal.Test.Nif
  config :appsignal, appsignal_diagnose_report: Appsignal.Diagnose.FakeReport

  config :appsignal,
    appsignal_diagnose_installation_report: Appsignal.Diagnose.FakeInstallationReport

  config :appsignal, appsignal: Appsignal.FakeAppsignal
  config :appsignal, appsignal_integration_logger: Appsignal.FakeIntegrationLogger
  config :appsignal, appsignal_transmitter: Appsignal.FakeTransmitter
  config :appsignal, appsignal_checkin_scheduler: Appsignal.FakeScheduler
  config :appsignal, appsignal_checkin_debounce: Appsignal.FakeDebounce
  config :appsignal, appsignal_keeper_timer: Appsignal.FakeTimer
  config :appsignal, inet: FakeInet
  config :appsignal, system: FakeSystem
  config :appsignal, io: FakeIO
  config :appsignal, file: FakeFile
  config :appsignal, os_internal: FakeOS

  config :appsignal, appsignal_monitor: Appsignal.Test.Monitor
  config :appsignal, appsignal_span: Appsignal.Test.Span
  config :appsignal, appsignal_tracer: Appsignal.Test.Tracer

  config :appsignal, deletion_delay: 100
  config :appsignal, appsignal_sdk_shutdown: 2_000
  config :appsignal, report_handler_failures: true
  config :appsignal, appsignal_checkin_heartbeat_interval_milliseconds: 10

  config :appsignal, :config,
    otp_app: :appsignal,
    push_api_key: "00000000-0000-0000-0000-000000000000",
    name: "AppSignal test suite app v0",
    env: "test",
    active: true

  config :appsignal,
    ecto_repos: [Appsignal.Test.Repo]

  import_config "phoenix.exs"
end
