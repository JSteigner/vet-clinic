defmodule VetClinicWeb.Schema do
  @moduledoc """
  The GraphQL schema: types, queries, mutations and the subscription, in
  sections per area (owners, pets, vets, appointments, search). It also sets
  up Dataloader and the mutation error middleware. Resolvers live in
  `VetClinicWeb.Resolvers`, one module per area.

  It's one module on purpose. Splitting the types into modules pulled in
  with `import_types` makes this schema depend on them at compile time, and
  through their resolvers on most of the app, so nearly any backend edit
  would recompile it (`mix precommit`'s xref check fails on that).
  """

  use Absinthe.Schema

  import Absinthe.Resolution.Helpers, only: [dataloader: 1]

  alias Absinthe.Middleware

  alias VetClinic.Clinic
  alias VetClinicWeb.Resolvers.Appointments
  alias VetClinicWeb.Resolvers.Owners
  alias VetClinicWeb.Resolvers.Pets
  alias VetClinicWeb.Resolvers.Search
  alias VetClinicWeb.Resolvers.Vets
  alias VetClinicWeb.Schema.Middleware.ChangesetErrors

  # Absinthe's :date and :datetime scalars. A library module, so it's no
  # compile-time dependency on the app.
  import_types Absinthe.Type.Custom

  ## Owners

  object :owner do
    field :id, non_null(:id)
    field :name, non_null(:string)
    field :email, non_null(:string)
    field :phone, :string

    @desc "When the owner was archived (soft-deleted), or null while active."
    field :archived_at, :datetime

    @desc "All of the owner's pets, including archived ones (check archivedAt)."
    field :pets, non_null(list_of(non_null(:pet))), resolve: dataloader(Clinic)
  end

  input_object :create_owner_input do
    field :name, non_null(:string)
    field :email, non_null(:string)
    field :phone, :string
  end

  input_object :update_owner_input do
    field :name, :string
    field :email, :string
    field :phone, :string
  end

  ## Pets

  enum :species do
    value :dog
    value :cat
    value :bird
    value :rabbit
    value :other
  end

  object :pet do
    field :id, non_null(:id)
    field :name, non_null(:string)
    field :species, non_null(:species)
    field :breed, :string
    field :birth_date, :date

    @desc "When the pet was archived (soft-deleted), or null while active."
    field :archived_at, :datetime

    field :owner, non_null(:owner), resolve: dataloader(Clinic)

    field :appointments, non_null(list_of(non_null(:appointment))), resolve: dataloader(Clinic)
  end

  input_object :create_pet_input do
    field :owner_id, non_null(:id)
    field :name, non_null(:string)
    field :species, non_null(:species)
    field :breed, :string
    field :birth_date, :date
  end

  input_object :update_pet_input do
    field :name, :string
    field :species, :species
    field :breed, :string
    field :birth_date, :date
  end

  ## Vets

  object :vet do
    field :id, non_null(:id)
    field :name, non_null(:string)
    field :email, non_null(:string)

    field :appointments, non_null(list_of(non_null(:appointment))), resolve: dataloader(Clinic)
  end

  input_object :create_vet_input do
    field :name, non_null(:string)
    field :email, non_null(:string)
  end

  input_object :update_vet_input do
    field :name, :string
    field :email, :string
  end

  ## Appointments

  enum :appointment_status do
    value :scheduled
    value :checked_in
    value :completed
    value :cancelled
  end

  object :appointment do
    field :id, non_null(:id)
    field :starts_at, non_null(:datetime)
    field :reason, non_null(:string)
    field :status, non_null(:appointment_status)
    field :pet, non_null(:pet), resolve: dataloader(Clinic)
    field :vet, non_null(:vet), resolve: dataloader(Clinic)
  end

  input_object :create_appointment_input do
    field :pet_id, non_null(:id)
    field :vet_id, non_null(:id)
    field :starts_at, non_null(:datetime)
    field :reason, non_null(:string)
  end

  @desc "Reschedule, or change the reason or vet. The pet can't be changed."
  input_object :update_appointment_input do
    field :starts_at, :datetime
    field :reason, :string
    field :vet_id, :id
  end

  ## Search

  enum :search_type do
    value :owner
    value :pet
    value :vet
  end

  @desc "Search results, grouped by type. Each group is only queried if selected."
  object :search_results do
    field :owners, non_null(list_of(non_null(:owner))), resolve: &Search.owners/3
    field :pets, non_null(list_of(non_null(:pet))), resolve: &Search.pets/3
    field :vets, non_null(list_of(non_null(:vet))), resolve: &Search.vets/3
  end

  ## Queries, mutations and the subscription

  query do
    # Owners

    @desc "Active owners, ordered by name."
    field :owners, non_null(list_of(non_null(:owner))) do
      resolve &Owners.list_owners/3
    end

    @desc "An active owner by ID, or an archived one with includeArchived."
    field :owner, :owner do
      arg :id, non_null(:id)
      arg :include_archived, :boolean, default_value: false
      resolve &Owners.get_owner/3
    end

    @desc "The owner of a pet."
    field :pet_owner, :owner do
      arg :pet_id, non_null(:id)
      resolve &Owners.get_pet_owner/3
    end

    # Pets

    @desc "An active pet by ID, or an archived one with includeArchived."
    field :pet, :pet do
      arg :id, non_null(:id)
      arg :include_archived, :boolean, default_value: false
      resolve &Pets.get_pet/3
    end

    @desc "An owner's active pets, ordered by name."
    field :owner_pets, non_null(list_of(non_null(:pet))) do
      arg :owner_id, non_null(:id)
      resolve &Pets.list_owner_pets/3
    end

    # Vets

    @desc "All vets, ordered by name."
    field :vets, non_null(list_of(non_null(:vet))) do
      resolve &Vets.list_vets/3
    end

    @desc "A vet by ID."
    field :vet, :vet do
      arg :id, non_null(:id)
      resolve &Vets.get_vet/3
    end

    # Appointments

    @desc """
    The clinic's IANA time zone, e.g. "America/Chicago". Dates in
    appointment queries are days in this zone.
    """
    field :clinic_time_zone, non_null(:string) do
      resolve &Appointments.clinic_time_zone/3
    end

    @desc """
    The whole clinic's schedule for a date in the clinic's time zone,
    ordered by start time. Defaults to today.
    """
    field :appointments, non_null(list_of(non_null(:appointment))) do
      arg :date, :date
      resolve &Appointments.list_daily_clinic_appointments/3
    end

    @desc "An appointment by ID."
    field :appointment, :appointment do
      arg :id, non_null(:id)
      resolve &Appointments.get_appointment/3
    end

    @desc """
    A vet's appointments, ordered by start time, optionally for one date.
    Filter by status, e.g. SCHEDULED for upcoming visits.
    """
    field :vet_appointments, non_null(list_of(non_null(:appointment))) do
      arg :vet_id, non_null(:id)
      arg :date, :date
      arg :status, :appointment_status
      resolve &Appointments.list_vet_appointments/3
    end

    @desc """
    A pet's appointments, ordered by start time. Filter by status, e.g.
    COMPLETED for history or SCHEDULED for upcoming visits.
    """
    field :pet_appointments, non_null(list_of(non_null(:appointment))) do
      arg :pet_id, non_null(:id)
      arg :status, :appointment_status
      arg :include_archived, :boolean, default_value: false
      resolve &Appointments.list_pet_appointments/3
    end

    @desc """
    The appointments of all of an owner's pets (archived pets included),
    ordered by start time. Filter by status, e.g. SCHEDULED for upcoming visits.
    """
    field :owner_appointments, non_null(list_of(non_null(:appointment))) do
      arg :owner_id, non_null(:id)
      arg :status, :appointment_status
      arg :include_archived, :boolean, default_value: false
      resolve &Appointments.list_owner_appointments/3
    end

    # Search

    @desc """
    Owners (name, email, phone), pets (name, species) and vets (name, email)
    matching `term`, case-insensitive, by name. `archived` searches archived
    owners and pets instead (vets aren't archived), and `includeArchived`
    searches them alongside the active ones; `types` limits the groups.
    Without a term of at least 2 characters, it lists the chosen groups when
    `archived` or `types` is given, and returns nothing otherwise.
    """
    field :search, non_null(:search_results) do
      arg :term, :string
      arg :archived, :boolean, default_value: false
      @desc "Also search archived owners and pets. `archived` takes precedence."
      arg :include_archived, :boolean, default_value: false
      arg :types, list_of(non_null(:search_type))
      @desc "Results per group, 1 to 50."
      arg :limit, :integer, default_value: 5
      resolve &Search.search/3
    end
  end

  mutation do
    # Owners

    field :create_owner, :owner do
      arg :input, non_null(:create_owner_input)
      resolve &Owners.create_owner/3
    end

    field :update_owner, :owner do
      arg :id, non_null(:id)
      arg :input, non_null(:update_owner_input)
      resolve &Owners.update_owner/3
    end

    @desc "Archives the owner and their pets, and cancels open appointments."
    field :delete_owner, :owner do
      arg :id, non_null(:id)
      resolve &Owners.delete_owner/3
    end

    @desc """
    Restores an archived owner and the pets archived with them. Cancelled
    appointments stay cancelled.
    """
    field :restore_owner, :owner do
      arg :id, non_null(:id)
      resolve &Owners.restore_owner/3
    end

    # Pets

    field :create_pet, :pet do
      arg :input, non_null(:create_pet_input)
      resolve &Pets.create_pet/3
    end

    field :update_pet, :pet do
      arg :id, non_null(:id)
      arg :input, non_null(:update_pet_input)
      resolve &Pets.update_pet/3
    end

    @desc "Archives the pet and cancels its open appointments."
    field :delete_pet, :pet do
      arg :id, non_null(:id)
      resolve &Pets.delete_pet/3
    end

    @desc "Restores an archived pet. Refused while its owner is archived."
    field :restore_pet, :pet do
      arg :id, non_null(:id)
      resolve &Pets.restore_pet/3
    end

    # Vets

    field :create_vet, :vet do
      arg :input, non_null(:create_vet_input)
      resolve &Vets.create_vet/3
    end

    field :update_vet, :vet do
      arg :id, non_null(:id)
      arg :input, non_null(:update_vet_input)
      resolve &Vets.update_vet/3
    end

    @desc "Deletes a vet. Fails while the vet still has appointments."
    field :delete_vet, :vet do
      arg :id, non_null(:id)
      resolve &Vets.delete_vet/3
    end

    # Appointments

    @desc "Book an appointment for a pet with a vet. Must be in the future."
    field :create_appointment, :appointment do
      arg :input, non_null(:create_appointment_input)
      resolve &Appointments.create_appointment/3
    end

    field :update_appointment, :appointment do
      arg :id, non_null(:id)
      arg :input, non_null(:update_appointment_input)
      resolve &Appointments.update_appointment/3
    end

    field :update_appointment_status, :appointment do
      arg :id, non_null(:id)
      arg :status, non_null(:appointment_status)
      resolve &Appointments.update_appointment_status/3
    end

    @desc "Deletes an appointment booked by mistake. Prefer cancelling it."
    field :delete_appointment, :appointment do
      arg :id, non_null(:id)
      resolve &Appointments.delete_appointment/3
    end
  end

  subscription do
    @desc "Fires when an appointment is booked, rescheduled or changes status."
    field :appointment_changed, non_null(:appointment) do
      config fn _args, _resolution -> {:ok, topic: "appointments"} end

      trigger [:create_appointment, :update_appointment, :update_appointment_status],
        topic: fn _appointment -> "appointments" end
    end
  end

  @impl true
  @spec context(map()) :: map()
  def context(context) do
    loader = Dataloader.add_source(Dataloader.new(), Clinic, Clinic.datasource())

    Map.put(context, :loader, loader)
  end

  @impl true
  @spec plugins() :: [atom()]
  def plugins do
    [Middleware.Dataloader | Absinthe.Plugin.defaults()]
  end

  # Mutations return changeset errors; turn them into one error per field.
  @impl true
  @spec middleware([Middleware.spec()], Absinthe.Type.Field.t(), Absinthe.Type.Object.t()) ::
          [Middleware.spec()]
  def middleware(middleware, _field, %{identifier: :mutation}) do
    middleware ++ [ChangesetErrors]
  end

  def middleware(middleware, _field, _object), do: middleware
end
