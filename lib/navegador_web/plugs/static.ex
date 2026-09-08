defmodule NavegadorWeb.Static do
  @moduledoc false

  @behaviour Plug

  @impl true
  @spec init(Plug.opts()) :: Plug.opts()
  def init(options), do: Plug.Static.init(options)

  @impl true
  @spec call(Plug.Conn.t(), Plug.opts()) :: Plug.Conn.t()
  def call(%Plug.Conn{path_info: []} = conn, options) do
    conn
    |> Map.put(:path_info, ["index.html"])
    |> Plug.Static.call(options)
  end

  def call(conn, options), do: Plug.Static.call(conn, options)
end
