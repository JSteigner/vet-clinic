defmodule VetClinicWeb.SpaControllerTest do
  # Not async: the tests point the controller at their own index.html
  # through application config.
  use VetClinicWeb.ConnCase, async: false

  alias VetClinicWeb.SpaController

  @index "<!doctype html><title>Vet Clinic</title><div id=\"root\"></div>"

  @pages ~w[
    /
    /owners
    /owners/5
    /pets/5
    /vets
    /vets/5
    /appointments/new
    /appointments/5
    /search
  ]

  describe "with a built frontend" do
    @describetag :tmp_dir

    setup %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "index.html")
      File.write!(path, @index)
      put_index_path(path)
    end

    for page <- @pages do
      test "GET #{page} serves index.html", %{conn: conn} do
        conn = get(conn, unquote(page))

        assert html_response(conn, 200) == @index
        assert get_resp_header(conn, "cache-control") == ["no-cache"]
      end
    end

    test "an unknown page is a 404", %{conn: conn} do
      conn = get(conn, "/nope")

      assert response(conn, 404) != @index
    end

    test "an unknown /api path is a JSON 404", %{conn: conn} do
      conn = get(conn, "/api/nope")

      assert json_response(conn, 404) == %{"errors" => %{"detail" => "Not Found"}}
    end

    test "a missing asset is a 404", %{conn: conn} do
      conn = get(conn, "/assets/missing.js")

      assert response(conn, 404) != @index
    end
  end

  describe "without a built frontend" do
    setup do
      put_index_path("/nonexistent/index.html")
    end

    test "a page is a 404 saying to build the frontend", %{conn: conn} do
      conn = get(conn, "/owners/5")

      assert text_response(conn, 404) =~ "The frontend isn't built"
    end
  end

  defp put_index_path(path) do
    previous = Application.get_env(:vet_clinic, SpaController)
    Application.put_env(:vet_clinic, SpaController, index_path: path)

    on_exit(fn -> restore_env(previous) end)
  end

  defp restore_env(nil), do: Application.delete_env(:vet_clinic, SpaController)
  defp restore_env(previous), do: Application.put_env(:vet_clinic, SpaController, previous)
end
