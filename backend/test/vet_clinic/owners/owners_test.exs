defmodule VetClinic.OwnersTest do
  use VetClinic.DataCase, async: true

  alias VetClinic.Owners

  describe "list_owners/0" do
    test "returns active owners ordered by name" do
      bea = owner_fixture(%{name: "Bea"})
      al = owner_fixture(%{name: "Al"})
      {:ok, _} = Owners.delete_owner(owner_fixture(%{name: "Cy"}))

      assert Enum.map(Owners.list_owners(), & &1.id) == [al.id, bea.id]
    end
  end

  describe "get_owner/1" do
    test "returns the owner" do
      owner = owner_fixture()

      assert Owners.get_owner(owner.id).id == owner.id
    end

    test "returns nil for an archived owner" do
      {:ok, owner} = Owners.delete_owner(owner_fixture())

      assert Owners.get_owner(owner.id) == nil
    end

    test "returns nil for an unknown id" do
      assert Owners.get_owner(-1) == nil
    end

    test "finds an archived owner with include_archived" do
      {:ok, owner} = Owners.delete_owner(owner_fixture())

      assert Owners.get_owner(owner.id, include_archived: true).id == owner.id
    end
  end

  describe "get_pet_owner/1" do
    test "returns the pet's owner" do
      owner = owner_fixture()
      pet = pet_fixture(%{owner_id: owner.id})

      assert Owners.get_pet_owner(pet.id).id == owner.id
    end

    test "returns nil for an unknown pet" do
      assert Owners.get_pet_owner(-1) == nil
    end
  end

  describe "create_owner/1" do
    test "creates an owner" do
      attrs = %{name: Person.name(), email: unique_email()}

      assert {:ok, owner} = Owners.create_owner(attrs)
      assert owner.name == attrs.name
      assert owner.archived_at == nil
    end

    test "returns an error changeset for invalid data" do
      assert {:error, changeset} = Owners.create_owner(%{name: nil, email: "not-an-email"})
      assert %{name: ["can't be blank"], email: ["must be a valid email"]} = errors_on(changeset)
    end

    test "rejects a duplicate email" do
      existing = owner_fixture()

      assert {:error, changeset} =
               Owners.create_owner(%{name: Person.name(), email: existing.email})

      assert %{email: ["has already been taken"]} = errors_on(changeset)
    end
  end

  describe "update_owner/2" do
    test "updates the owner" do
      new_name = Person.name()

      assert {:ok, owner} = Owners.update_owner(owner_fixture(), %{name: new_name})
      assert owner.name == new_name
    end

    test "returns an error changeset for invalid data" do
      assert {:error, changeset} = Owners.update_owner(owner_fixture(), %{email: "nope"})
      assert %{email: ["must be a valid email"]} = errors_on(changeset)
    end
  end

  describe "delete_owner/1" do
    setup do
      owner = owner_fixture()
      pet = pet_fixture(%{owner_id: owner.id})

      %{
        owner: owner,
        pet: pet,
        scheduled: appointment_fixture(%{pet_id: pet.id}),
        checked_in: past_appointment_fixture(%{pet_id: pet.id, status: :checked_in}),
        completed: past_appointment_fixture(%{pet_id: pet.id, status: :completed})
      }
    end

    test "archives the owner and their pets at the same time", %{owner: owner, pet: pet} do
      assert {:ok, archived} = Owners.delete_owner(owner)
      assert archived.archived_at

      assert Repo.reload!(pet).archived_at == archived.archived_at
    end

    test "cancels open appointments but keeps completed ones", context do
      {:ok, _} = Owners.delete_owner(context.owner)

      assert Repo.reload!(context.scheduled).status == :cancelled
      assert Repo.reload!(context.checked_in).status == :cancelled
      assert Repo.reload!(context.completed).status == :completed
    end

    test "leaves other owners alone", %{owner: owner} do
      other_pet = pet_fixture()
      other_appointment = appointment_fixture(%{pet_id: other_pet.id})

      {:ok, _} = Owners.delete_owner(owner)

      refute Repo.reload!(other_pet).archived_at
      assert Repo.reload!(other_appointment).status == :scheduled
    end
  end

  describe "restore_owner/1" do
    setup do
      owner = owner_fixture()
      pet = pet_fixture(%{owner_id: owner.id})
      # Archived on its own, earlier than the owner.
      earlier_pet =
        %{owner_id: owner.id}
        |> pet_fixture()
        |> Ecto.Changeset.change(archived_at: ~U[2026-01-01 00:00:00Z])
        |> Repo.update!()

      appointment = appointment_fixture(%{pet_id: pet.id})
      {:ok, archived} = Owners.delete_owner(owner)

      %{owner: archived, pet: pet, earlier_pet: earlier_pet, appointment: appointment}
    end

    test "restores the owner and the pets archived with them", %{owner: owner, pet: pet} do
      assert {:ok, restored} = Owners.restore_owner(owner)
      assert restored.archived_at == nil

      assert Repo.reload!(pet).archived_at == nil
      assert Owners.get_owner(owner.id)
    end

    test "leaves pets archived earlier on their own archived", context do
      {:ok, _} = Owners.restore_owner(context.owner)

      assert Repo.reload!(context.earlier_pet).archived_at == ~U[2026-01-01 00:00:00Z]
    end

    test "leaves cancelled appointments cancelled", context do
      {:ok, _} = Owners.restore_owner(context.owner)

      assert Repo.reload!(context.appointment).status == :cancelled
    end

    test "does nothing to an active owner's pets" do
      owner = owner_fixture()
      pet = pet_fixture(%{owner_id: owner.id})

      assert {:ok, restored} = Owners.restore_owner(owner)
      assert restored.archived_at == nil
      assert Repo.reload!(pet).archived_at == nil
    end
  end

  describe "search_owners/2" do
    test "matches names and emails, case-insensitively" do
      owner_fixture(%{name: "Maria Lopez", email: "ml@example.com"})
      owner_fixture(%{name: "James Carter", email: "jc@example.com"})

      assert names(Owners.search_owners("LOP", limit: 5)) == ["Maria Lopez"]
      assert names(Owners.search_owners("JC@", limit: 5)) == ["James Carter"]
    end

    test "matches phone numbers by their digits, with or without punctuation" do
      owner_fixture(%{name: "Maria Lopez", email: "ml@example.com", phone: "555-0101"})
      owner_fixture(%{name: "James Carter", email: "jc@example.com", phone: nil})

      assert names(Owners.search_owners("5550101", limit: 5)) == ["Maria Lopez"]
      assert names(Owners.search_owners("555 01", limit: 5)) == ["Maria Lopez"]
    end

    test "searches archived owners only when asked" do
      {:ok, _} = Owners.delete_owner(owner_fixture(%{name: "Maria Lopez"}))

      assert Owners.search_owners("maria", limit: 5) == []
      assert names(Owners.search_owners("maria", archived: true, limit: 5)) == ["Maria Lopez"]
    end

    test "searches archived owners alongside active ones with include_archived" do
      owner_fixture(%{name: "James Carter"})
      {:ok, _} = Owners.delete_owner(owner_fixture(%{name: "Maria Lopez"}))

      assert names(Owners.search_owners(nil, include_archived: true, limit: 5)) ==
               ["James Carter", "Maria Lopez"]

      assert names(Owners.search_owners(nil, archived: true, include_archived: true, limit: 5)) ==
               ["Maria Lopez"]
    end

    test "lists owners by name for a nil term, up to the limit" do
      owner_fixture(%{name: "Maria Lopez"})
      owner_fixture(%{name: "James Carter"})

      assert names(Owners.search_owners(nil, limit: 5)) == ["James Carter", "Maria Lopez"]
      assert names(Owners.search_owners(nil, limit: 1)) == ["James Carter"]
    end
  end

  defp names(owners), do: Enum.map(owners, & &1.name)
end
