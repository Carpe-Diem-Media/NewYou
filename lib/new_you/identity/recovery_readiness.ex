defmodule NewYou.Identity.RecoveryReadiness do
  @moduledoc """
  Loads the code a Recovery request transaction uses before the application
  admits requests.

  An interactive BEAM loads each module on its first call. Without this step a
  fresh DEV or TEST runtime loads about 185 modules inside its first Recovery
  request, within the 350 ms transaction budget (WELL-167). `NewYou.Application`
  calls `prepare/0` before it starts any child, so the Repo, Oban and the
  Endpoint are not running yet. Preparation only loads modules: it calls no
  Recovery function, makes no query, holds no lock and writes nothing. An
  embedded release has already loaded every module from its boot script, and
  the call then only confirms that.

  The list is the union of the modules that the first resumed and the first
  held Recovery request loaded in a fresh TEST runtime, without the TEST-only
  `NewYou.Proof` seams. None of these
  modules has an `on_load` hook. When Recovery is compiled out, outside DEV and
  TEST or without verification fixtures, the list is empty and preparation does
  nothing.
  """

  @enabled Mix.env() in [:dev, :test] and
             Application.compile_env(:new_you, :verification_development_fixtures, false)

  @modules if @enabled,
             do: [
               # ash
               Ash.Actions.Aggregate,
               Ash.Actions.BulkManualActionHelpers,
               Ash.Actions.Create,
               Ash.Actions.Helpers,
               Ash.Actions.Helpers.Bulk,
               Ash.Actions.ManagedRelationships,
               Ash.Actions.Read,
               Ash.Actions.Read.Calculations,
               Ash.Actions.Update,
               Ash.Actions.Update.Bulk,
               Ash.AggregateOpts,
               Ash.BehaviourHelpers,
               Ash.Changeset,
               Ash.CreateOptions,
               Ash.DataLayer,
               Ash.Expr,
               Ash.Filter,
               Ash.Filter.Runtime,
               Ash.Helpers,
               Ash.LoadOpts,
               Ash.Notifier,
               Ash.Page,
               Ash.ProcessHelpers,
               Ash.Query,
               Ash.Query.Aggregate,
               Ash.Query.Aggregate.Opts,
               Ash.Query.BooleanExpression,
               Ash.Query.Function,
               Ash.Query.Function.Error,
               Ash.Query.Function.If,
               Ash.Query.Function.IsDistinctFrom,
               Ash.Query.Function.IsNil,
               Ash.Query.Function.Now,
               Ash.Query.Function.RequiredError,
               Ash.Query.Function.Type,
               Ash.Query.Not,
               Ash.Query.Operator,
               Ash.Query.Operator.Basic.Plus,
               Ash.Query.Operator.Eq,
               Ash.Query.Operator.GreaterThan,
               Ash.Query.Operator.In,
               Ash.Query.Operator.IsNil,
               Ash.Query.Operator.LessThanOrEqual,
               Ash.Query.Operator.NotEq,
               Ash.Query.Signatures,
               Ash.Query.Type,
               Ash.ReadOneOpts,
               Ash.Resource,
               Ash.Resource.Change,
               Ash.Resource.Change.Context,
               Ash.Resource.Change.Filter,
               Ash.Resource.Change.Increment,
               Ash.Resource.Change.SetAttribute,
               Ash.Resource.Change.SetAttribute.Opts,
               Ash.Resource.Preparation,
               Ash.Resource.Preparation.Build,
               Ash.Resource.Preparation.Context,
               Ash.Resource.Validation,
               Ash.Resource.Validation.Context,
               Ash.Resource.Validation.Present,
               Ash.Resource.Validation.Present.Opts,
               Ash.Subject,
               Ash.Temporal,
               Ash.ToTenant,
               Ash.ToTenant.Atom,
               Ash.Tracer,
               Ash.TransactionOpts,
               Ash.Type,
               Ash.Type.Atom,
               Ash.Type.Atom.EctoType,
               Ash.Type.Binary,
               Ash.Type.Binary.EctoType,
               Ash.Type.Boolean,
               Ash.Type.Boolean.EctoType,
               Ash.Type.CompositeTypeHelpers,
               Ash.Type.DateTime,
               Ash.Type.Helpers,
               Ash.Type.Integer,
               Ash.Type.Integer.EctoType,
               Ash.Type.Map,
               Ash.Type.Map.EctoType,
               Ash.Type.NewType,
               Ash.Type.String,
               Ash.Type.String.EctoType,
               Ash.Type.UUID,
               Ash.Type.UUID.EctoType,
               Ash.Type.UUIDv7,
               Ash.Type.UUIDv7.EctoType,
               Ash.Type.UtcDatetime,
               Ash.Type.UtcDatetime.EctoType,
               Ash.Type.UtcDatetimeUsec,
               Ash.Type.UtcDatetimeUsec.EctoType,
               Ash.UUID,
               Ash.UUIDv7,
               Ash.UpdateOpts,
               Comp,
               # ash_authentication
               AshAuthentication.Jwt,
               AshAuthentication.Jwt.Config,
               AshAuthentication.Secret,
               AshAuthentication.TokenResource.StoreTokenChange,
               # ash_postgres
               AshPostgres.CustomIndex,
               AshPostgres.DataLayer,
               AshPostgres.DataLayer.Info,
               AshPostgres.Merge,
               AshPostgres.SqlImplementation,
               AshPostgres.Timestamptz,
               AshPostgres.TimestamptzUsec,
               AshPostgres.TimestamptzUsec.EctoType,
               AshPostgres.Type.StringWrapper,
               AshPostgres.Type.StringWrapper.EctoType,
               AshPostgres.Upsert,
               # ash_sql
               AshSql,
               AshSql.Aggregate,
               AshSql.Aggregate.Lateral,
               AshSql.Aggregate.Lateral.Query,
               AshSql.AggregateQuery,
               AshSql.Atomics,
               AshSql.Bindings,
               AshSql.Calculation,
               AshSql.Expr,
               AshSql.Filter,
               AshSql.Join,
               AshSql.Query,
               AshSql.Sort,
               # ash_state_machine
               AshStateMachine,
               AshStateMachine.BuiltinChanges.TransitionState,
               AshStateMachine.Errors.NoMatchingTransition,
               AshStateMachine.Info,
               # ecto
               Ecto.Adapter.Queryable,
               Ecto.Changeset,
               Ecto.ParameterizedType,
               Ecto.Query,
               Ecto.Query.Builder,
               Ecto.Query.Builder.Dynamic,
               Ecto.Query.Builder.Filter,
               Ecto.Query.Builder.From,
               Ecto.Query.Builder.LimitOffset,
               Ecto.Query.Builder.Lock,
               Ecto.Query.Builder.Select,
               Ecto.Query.Builder.Update,
               Ecto.Queryable,
               Ecto.Queryable.Atom,
               Ecto.Queryable.Ecto.Query,
               Ecto.Queryable.Tuple,
               Ecto.Repo.Assoc,
               Ecto.Repo.Preloader,
               Ecto.Repo.Queryable,
               Ecto.Repo.Schema,
               Ecto.Repo.Transaction,
               Ecto.Schema.Loader,
               Ecto.Type,
               # elixir
               NaiveDateTime,
               String.Chars.Version,
               # jason
               Jason.Encode,
               # joken
               Joken,
               Joken.Claim,
               Joken.Config,
               Joken.CurrentTime.OS,
               Joken.Hooks,
               Joken.Signer,
               # jose
               :jose,
               :jose_base64url,
               :jose_json_otp,
               :jose_jwa_base64url,
               :jose_jwk,
               :jose_jwk_kty,
               :jose_jwk_kty_oct,
               :jose_jwk_oct,
               :jose_jws,
               :jose_jws_alg_hmac,
               :jose_jwt,
               JOSE,
               JOSE.JWK,
               JOSE.JWS,
               JOSE.JWT,
               # new_you
               NewYou,
               NewYou.Content.ProductAuthority,
               NewYou.Content.RecoveryMessage,
               NewYou.Identity.Changes.SetTokenAccount,
               NewYou.Identity.Email,
               NewYou.Identity.Recovery,
               NewYou.Secrets,
               # postgrex
               Postgrex.Extensions.Timestamp,
               Postgrex.Extensions.TimestampTZ,
               # spark
               Spark.Regex
             ],
             else: []

  @typedoc "At most five `{module, reason}` pairs from `:code.ensure_modules_loaded/1`."
  @type failure :: {:recovery_readiness, pos_integer(), [{module(), atom()}]}

  @doc "The modules that `prepare/0` loads."
  @spec modules() :: [module()]
  def modules, do: @modules

  @doc """
  Loads the declared modules. Returns `{:error, failure}` when any module cannot
  load, with the failure count and at most five module and reason pairs, so the
  application does not start without them.
  """
  @spec prepare() :: :ok | {:error, failure()}
  def prepare, do: load(@modules)

  @doc false
  @spec load([module()]) :: :ok | {:error, failure()}
  def load([]), do: :ok

  def load(modules) do
    case :code.ensure_modules_loaded(modules) do
      :ok ->
        :ok

      {:error, failures} ->
        {:error, {:recovery_readiness, length(failures), Enum.take(failures, 5)}}
    end
  end
end
