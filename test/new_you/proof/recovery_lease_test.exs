defmodule NewYou.Proof.RecoveryLeaseTest do
  use ExUnit.Case, async: true
  alias NewYou.Proof.RecoveryLease

  test "only the exact client and timeout on the monitored exit classify as expiry" do
    client = "#PID<0.100.0>"

    msg =
      "client #{client} timed out because it queued and checked out the connection for longer than 350ms"

    reason = fn text -> {:shutdown, %DBConnection.ConnectionError{message: text}} end
    assert RecoveryLease.classify(reason.(msg <> "\nprivate stack"), client) == :checkout_deadline
    assert RecoveryLease.classify(reason.(msg), "#PID<0.101.0>") == :unknown
    assert RecoveryLease.classify(reason.(msg <> "0"), client) == :unknown

    assert RecoveryLease.classify(reason.(String.replace(msg, "350ms", "250ms")), client) ==
             :unknown

    assert RecoveryLease.classify(:noproc, client) == :unknown
  end

  test "native pilot child retains exact genuine group event and binding without spoofing PR context" do
    head = String.duplicate("a", 40)
    tree = String.duplicate("b", 40)
    base = String.duplicate("c", 40)
    ref = "refs/heads/gh-readonly-queue/well-571-merge-queue-pilot/pr-1-inert"

    env = %{
      "GITHUB_ACTIONS" => "true",
      "RUNNER_ENVIRONMENT" => "github-hosted",
      "GITHUB_EVENT_NAME" => "merge_group",
      "GITHUB_REPOSITORY" => "Carpe-Diem-Media/NewYou",
      "GITHUB_REPOSITORY_ID" => "1332946467",
      "GITHUB_SHA" => head,
      "GITHUB_REF" => ref,
      "GITHUB_RUN_ID" => "10",
      "GITHUB_RUN_ATTEMPT" => "2",
      "NEWYOU_QUEUE_AUTHORITY_APP" =>
        Jason.encode!(%{
          "id" => 9999,
          "installation_id" => 7777,
          "slug" => "synthetic-pilot",
          "repository_id" => 1_332_946_467
        })
    }

    event = %{
      "action" => "checks_requested",
      "repository" => %{"id" => 1_332_946_467, "full_name" => "Carpe-Diem-Media/NewYou"},
      "merge_group" => %{
        "head_sha" => head,
        "head_ref" => ref,
        "base_ref" => "refs/heads/well-571-merge-queue-pilot",
        "base_sha" => base,
        "head_commit" => %{"id" => head, "tree_id" => tree}
      }
    }

    binding = %{
      "kind" => "merge-group-pair-v3",
      "event" => "merge_group",
      "repository" => "Carpe-Diem-Media/NewYou",
      "repository_id" => 1_332_946_467,
      "head_repository_id" => 1_332_946_467,
      "sha" => head,
      "head" => head,
      "tree" => tree,
      "event_base" => base,
      "group_ref" => ref,
      "base_ref" => "well-571-merge-queue-pilot",
      "queue_id" => "pilot-queue",
      "policy" => %{
        "schema" => "newyou-pilot-broker-admin-policy/v2",
        "repository_id" => 1_332_946_467,
        "queue_id" => "pilot-queue",
        "authority_app_id" => 9999,
        "rest_configuration" => %{
          "check_response_timeout_minutes" => 45,
          "max_entries_to_build" => 2,
          "max_entries_to_merge" => 1,
          "min_entries_to_merge" => 1,
          "min_entries_to_merge_wait_minutes" => 1,
          "merge_method" => "MERGE",
          "grouping_strategy" => "ALLGREEN"
        },
        "native_configuration" => %{
          "queue_id" => "pilot-queue",
          "configuration" => %{
            "checkResponseTimeout" => 2700,
            "maximumEntriesToBuild" => 2,
            "maximumEntriesToMerge" => 1,
            "minimumEntriesToMerge" => 1,
            "minimumEntriesToMergeWaitTime" => 60,
            "mergeMethod" => "MERGE",
            "mergingStrategy" => "ALLGREEN"
          },
          "pilot_rule_revision" => "2026-01-01T00:00:00.000000+00:00",
          "pilot_projection_sha256" => String.duplicate("d", 64)
        }
      },
      "run" => 10,
      "attempt" => 2,
      "entries" => [%{"candidate" => head, "tree" => tree, "base" => base}]
    }

    assert RecoveryLease.valid_group_context?(env, event, binding)

    for {key, invalid} <- [
          {"GITHUB_EVENT_NAME", "push"},
          {"GITHUB_ACTIONS", "false"},
          {"RUNNER_ENVIRONMENT", "self-hosted"},
          {"GITHUB_REPOSITORY_ID", "1"},
          {"GITHUB_SHA", base},
          {"GITHUB_REF", "refs/heads/main"},
          {"GITHUB_RUN_ID", "11"},
          {"GITHUB_RUN_ATTEMPT", "3"},
          {"NEWYOU_QUEUE_AUTHORITY_APP", "{}"}
        ] do
      refute RecoveryLease.valid_group_context?(Map.put(env, key, invalid), event, binding)
    end

    refute RecoveryLease.valid_group_context?(env, Map.put(event, "pull_request", %{}), binding)
    refute RecoveryLease.valid_group_context?(env, Map.put(event, "action", "destroyed"), binding)

    refute RecoveryLease.valid_group_context?(
             env,
             put_in(event, ["merge_group", "base_ref"], "refs/heads/main"),
             binding
           )

    refute RecoveryLease.valid_group_context?(
             env,
             event,
             Map.put(binding, "kind", "integration-pair-v1")
           )

    refute RecoveryLease.valid_group_context?(
             env,
             event,
             Map.put(binding, "kind", "merge-group-pair-v1")
           )

    refute RecoveryLease.valid_group_context?(env, event, Map.delete(binding, "policy"))

    for schema <- [
          "newyou-pilot-broker-admin-policy/v1",
          "newyou-pilot-broker-public-policy/v2",
          "newyou-pilot-admin-policy/v1",
          "unknown",
          nil
        ] do
      refute RecoveryLease.valid_group_context?(
               env,
               event,
               put_in(binding, ["policy", "schema"], schema)
             )
    end

    refute RecoveryLease.valid_group_context?(
             env,
             event,
             update_in(binding, ["policy"], &Map.delete(&1, "schema"))
           )

    refute RecoveryLease.valid_group_context?(
             env,
             event,
             put_in(binding, ["policy", "repository_id"], 1)
           )

    refute RecoveryLease.valid_group_context?(
             env,
             event,
             put_in(binding, ["policy", "authority_app_id"], 15_368)
           )

    refute RecoveryLease.valid_group_context?(
             env,
             event,
             Map.put(binding, "kind", "merge-group-pair-v2")
           )

    refute RecoveryLease.valid_group_context?(
             env,
             event,
             put_in(binding, ["policy", "queue_id"], "other")
           )

    refute RecoveryLease.valid_group_context?(env, event, Map.put(binding, "pr", 1))
    refute RecoveryLease.valid_group_context?(env, event, Map.put(binding, "entries", []))
    refute RecoveryLease.valid_group_context?(env, event, Map.put(binding, "tree", base))
  end

  test "rejects private data, impossible durations and out-of-range ordinals in child reports" do
    assert RecoveryLease.parse("private data") == []

    assert RecoveryLease.parse("P815_LEASE 0 unknown transition lease_lost 999999999999 2 3") ==
             []

    assert RecoveryLease.parse("P815_LEASE 0 unknown private lease_lost 1 2 3") == []

    assert RecoveryLease.parse("P815_LEASE 10 checkout_deadline transition lease_lost 1 2 -1") ==
             []

    assert RecoveryLease.parse("P815_LEASE checkout_deadline transition lease_lost 1 2 -1") == []

    assert [%{ordinal: 0, closure: :checkout_deadline, operation: :transition}] =
             RecoveryLease.parse("P815_LEASE 0 checkout_deadline transition lease_lost 1 2 -1")
  end
end
