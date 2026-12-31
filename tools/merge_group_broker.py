"""Private, explicit native queue authority operator for the isolated WELL-571 pilot.

Never run this private operator in GitHub Actions. No credentials belong in a
workflow, artifact, check output, command argument, repository or log. The
dedicated App may write its own Checks only; it must not modify refs, reviews,
queue entries or rules. This file is a source-only prototype until the actual
App, least-privilege installation, exact dual-check pilot and live contract
have been independently qualified.
"""
from __future__ import annotations

import argparse
import base64
from contextlib import contextmanager
from collections import Counter
from datetime import datetime, timedelta, timezone
import fcntl
import hashlib
import io
import json
import os
import pwd
import secrets
from pathlib import Path
import re
import stat
import subprocess
import ssl
import sys
import time
from urllib.parse import quote, urlencode
from urllib import request as urlrequest, error as urlerror
import zipfile

from tools import merge_group_ci as q, merge_group_policy as policy
from tools import merge_group_attestation as external, newyou_attest as accounts
from tools import merge_group_broker_contract as contract
from tools.hosted_verification import decode, unique_rows, step_passed

REPO, REPO_ID, PILOT = q.REPO, q.REPO_ID, q.PILOT
ORG, ORG_ID = "Carpe-Diem-Media", 352920747
AUTHORITY = "NewYou Queue Authority"
BEGIN_SCHEMA = "newyou-queue-authority-begin/v1"
OBS_SCHEMA = "newyou-queue-authority-observation/v1"
FINAL_SCHEMA = "newyou-queue-authority-final/v1"
FAILURE_SCHEMA = "newyou-queue-authority-failure/v1"
EVENT_SCHEMA = "newyou-merge-group-event/v1"
GROUP_KIND = "merge-group-pair-v3"
SCOPE = "newyou-merge-queue-pilot-scope/v3"
EXTERNAL_PREFIX = "newyou-queue-authority/v1:"
ROUTE_UPLOAD = "Preserve genuine queue event identity"
FOUNDATION = "Foundation Integrity"
ACTIONS_APP = 15368
PERMISSIONS = {"checks": "write", "metadata": "read", "contents": "read",
               "pull_requests": "read", "actions": "read", "merge_queues": "read"}
MAX_EVENT_ZIP = 64 * 1024
MAX_SUMMARY = 60000
HEARTBEAT_SECONDS, TTL_SECONDS, MAX_WAIT_SECONDS = 15, 60, 45 * 60
MAX_AUTHORITY_READ_SECONDS = 45
CUSTODY_SCHEMA = "newyou-queue-authority-custody/v1"
INSTALLATION_SCHEMA = "newyou-queue-app-installation-selection/v1"
INSTALLATION_ATTEST = "newyou-queue-app-installation-attestation/v1"
INSTALLATION_METADATA_SCHEMA = "newyou-queue-app-installation-selection/v2"
INSTALLATION_METADATA_ATTEST = "newyou-queue-app-installation-attestation/v2"
METADATA_INVENTORY_SCHEMA = "newyou-dedicated-app-metadata-inventory-qualification/v2"
METADATA_SOURCE = "actual_app_installation_metadata_inventory"
INSTALLATION_ATTEST_PREFIX = "newyou-queue-app-installation-attestation/"
INSTALLATION_MAX_AGE_SECONDS = 300


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def same(a, b):
    return policy.same(a, b)


def now_utc():
    return datetime.now(timezone.utc)


def when(value):
    return q.provider_time(value)


def iso(value):
    require(isinstance(value, datetime) and value.tzinfo is not None, "missing trusted clock")
    return value.astimezone(timezone.utc).isoformat(timespec="microseconds")


def compact(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)


def bounded_id(value):
    return type(value) is int and value > 0


def app_identity(app_id, installation_id, slug):
    require(bounded_id(app_id) and app_id != ACTIONS_APP and bounded_id(installation_id)
            and isinstance(slug, str) and re.fullmatch(r"[a-z0-9-]{1,80}", slug),
            "invalid dedicated App selector")
    return {"id": app_id, "installation_id": installation_id, "slug": slug,
            "repository_id": REPO_ID}


def validate_app(value):
    require(isinstance(value, dict) and set(value) == {"id", "installation_id", "slug", "repository_id"}
            and same(value, app_identity(value["id"], value["installation_id"], value["slug"])),
            "invalid exact App identity")
    return value


def validate_permissions(permissions):
    # No write credential except the App's own Checks API. No rules, refs,
    # merge, pull-request or administrative mutation privileges.
    require(isinstance(permissions, dict) and same(permissions, PERMISSIONS),
            "dedicated App permission grant differs from reviewed minimum")


def validate_org(owner):
    require(isinstance(owner, dict) and owner.get("login") == ORG
            and owner.get("id") == ORG_ID and owner.get("type") == "Organization",
            "dedicated App or installation is not owned by the canonical organization")


def validate_installation(app, installation, identity):
    validate_app(identity)
    require(app.get("id") == identity["id"] and app.get("slug") == identity["slug"],
            "authenticated App identity differs")
    validate_org(app.get("owner"))
    validate_permissions(app.get("permissions"))
    require(installation.get("id") == identity["installation_id"]
            and installation.get("app_id") == identity["id"]
            and installation.get("app_slug") == identity["slug"]
            and installation.get("target_id") == ORG_ID
            and installation.get("target_type") == "Organization"
            and installation.get("repository_selection") == "selected"
            and "suspended_at" in installation and installation["suspended_at"] is None,
            "actual selected repository App installation differs or is suspended")
    validate_org(installation.get("account"))
    validate_permissions(installation.get("permissions"))


def b64url(raw):
    return base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")


def jwt_for_key(key_file, app_id, clock=now_utc):
    """Create short-lived App JWT privately; no key bytes or JWT are printed."""
    require(not os.environ.get("GITHUB_ACTIONS") and not os.environ.get("RUNNER_ENVIRONMENT"),
            "private broker credentials are forbidden inside hosted workers")
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC
    fd = os.open(os.fspath(key_file), flags)
    try:
        meta = os.fstat(fd)
        require(stat.S_ISREG(meta.st_mode) and meta.st_uid == os.getuid()
                and not meta.st_mode & 0o077 and meta.st_nlink == 1
                and 0 < meta.st_size <= 65536, "App key must be a private owned regular file")
        epoch = int(clock().timestamp())
        message = (b64url(compact({"alg": "RS256", "typ": "JWT"}).encode()) + "." +
                   b64url(compact({"iat": epoch - 60, "exp": epoch + 480, "iss": str(app_id)}).encode()))
        # The key is referenced only by an exact open descriptor; no secret
        # appears in process arguments or Python exception messages.
        result = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", f"/proc/self/fd/{fd}"],
            input=message.encode(), capture_output=True, check=False, timeout=10, pass_fds=(fd,))
        require(result.returncode == 0 and 128 <= len(result.stdout) <= 1024,
                "private App JWT signing failed")
        return message + "." + b64url(result.stdout)
    finally:
        os.close(fd)


class Transport:
    """Private fixed-host authenticated API; secret never in argv/output."""

    def __init__(self, token):
        require(isinstance(token, str) and 16 <= len(token) <= 8192
                and not any(c.isspace() for c in token), "invalid private App authentication")
        self._token = token

    def raw(self, *args, payload=None, timeout=60):
        require(not os.environ.get("GITHUB_ACTIONS") and not os.environ.get("RUNNER_ENVIRONMENT"),
                "private broker transport cannot run on a hosted worker")
        env = dict(os.environ)
        for key in ("GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN",
                    "GH_HOST", "GH_DEBUG", "DEBUG"):
            env.pop(key, None)
        env["GH_TOKEN"] = self._token
        argv = ["gh", "api", "--hostname", "github.com", *args]
        if payload is not None:
            argv += ["--input", "-"]
        try:
            result = subprocess.run(argv, input=compact(payload).encode() if payload is not None else None,
                                    capture_output=True, env=env, timeout=timeout, check=False)
        except (OSError, subprocess.SubprocessError) as exc:
            raise ValueError("private provider request unavailable") from exc
        require(result.returncode == 0, "private provider request failed; reconcile readback")
        return result.stdout

    def json(self, path, *, method="GET", payload=None):
        args = ("--method", method, path)
        return decode(self.raw(*args, payload=payload))


class NoProviderRedirect(urlrequest.HTTPRedirectHandler):
    """Never forward an App JWT or inventory token to another URL."""
    def redirect_request(self, *args, **kwargs):
        return None


def positive_request_id(meta):
    value=meta.get("request_id")
    return isinstance(value,str) and 0<len(value)<=256


class FixedBearer:
    """Private verified-TLS Bearer transport with a closed endpoint contract.

    Subclasses restrict actual paths/methods/payload. No secret in argv,
    environment, logging, exception text or output; no redirects or anonymous
    fallback. The installed CLI remains separate for the scoped operational
    installation token which may need artifact downloads.
    """
    def __init__(self, token, opener=None):
        require(isinstance(token,str) and 16 <= len(token) <= 8192
                and not any(c.isspace() for c in token), "invalid private Bearer credential")
        self._token=token
        self.opener=opener or urlrequest.build_opener(
            urlrequest.HTTPSHandler(context=ssl.create_default_context()),NoProviderRedirect())

    def _read(self,path,method,payload,expected):
        require(not os.environ.get("GITHUB_ACTIONS") and not os.environ.get("RUNNER_ENVIRONMENT"),
                "private Bearer transport forbidden in hosted workflow")
        req=urlrequest.Request("https://api.github.com/"+path,method=method,
            data=None if payload is None else compact(payload).encode(),
            headers={"Authorization":"Bearer "+self._token,"Accept":"application/vnd.github+json",
                     "X-GitHub-Api-Version":"2022-11-28","User-Agent":"NewYou-private-app-qualification",
                     **({"Content-Type":"application/json"} if payload is not None else {})})
        try:
            with self.opener.open(req,timeout=20) as response:
                require(response.status==expected, "private Bearer provider status differs")
                raw=response.read(1048577)
                require(len(raw)<=1048576,"private Bearer provider response exceeds bound")
                meta={"status":response.status,"request_id":response.headers.get("X-GitHub-Request-Id"),
                      "link":response.headers.get("Link")}
                # A successful201 token grant must reach a narrowly
                # authorized caller even if ancillary metadata is absent;
                # otherwise a known issued token cannot be revoked. No
                # credential may be used until its caller validates the ID.
                require(expected==201 or positive_request_id(meta),
                        "actual provider request identity absent")
        except urlerror.HTTPError as exc:
            exc.close()
            raise ValueError("private Bearer provider request unavailable; reconcile readback") from None
        except (OSError,urlerror.URLError,TimeoutError):
            raise ValueError("private Bearer provider request unavailable; reconcile readback") from None
        require(bool(raw) if expected != 204 else not raw, "private Bearer provider body differs")
        return (q.strict_json(raw.decode()) if raw else None),meta


class JwtTransport(FixedBearer):
    """Only exact App identity/installation and two reviewed token requests."""
    def __init__(self, token, identity, opener=None, revoke_transport=None):
        self.identity=validate_app(identity)
        self.revoke_transport=revoke_transport
        super().__init__(token,opener)

    def request(self,path,*,method="GET",payload=None):
        install=f"app/installations/{self.identity['installation_id']}"
        if method=="GET":
            require(path in ("app",install,f"repos/{REPO}/installation") and payload is None,
                    "unapproved App JWT read path")
            return self._read(path,method,payload,200)
        require(method=="POST" and path==install+"/access_tokens"
                and (same(payload,{"permissions":{"metadata":"read"}})
                     or same(payload,{"repository_ids":[REPO_ID],"permissions":PERMISSIONS})),
                "unapproved App JWT token path or permission set")
        return self._read(path,method,payload,201)

    def json(self,path,*,method="GET",payload=None):
        value,meta=self.request(path,method=method,payload=payload)
        if method=="POST" and not positive_request_id(meta):
            # Operational enrollment also must not discard a readable own
            # successfully issued bearer or use it without request identity.
            if isinstance(value,dict) and isinstance(value.get("token"),str):
                revoker=(self.revoke_transport or MetadataInventoryTransport)(value["token"])
                require(revoker.revoke()["status"]==204,"own issued token revocation not confirmed")
            raise ValueError("actual issued token request identity absent; hold")
        return value


class MetadataInventoryTransport(FixedBearer):
    """Metadata-only token has only one inventory read and its own revoke."""
    def inventory(self):
        return self._read("installation/repositories?per_page=100","GET",None,200)

    def revoke(self):
        return self._read("installation/token","DELETE",None,204)[1]


def validate_metadata_inventory(record, identity, clock=now_utc):
    """Exact independently authenticated API inventory receipt, never UI."""
    fields={"schema","app","organization","source","repository_selection","selected_count",
            "selected_repositories","installation_permissions","inventory_token_permissions",
            "caller_repository_filter","complete_inventory","installation_updated_at",
            "installation_revision_before","installation_revision_after","token_issued_at",
            "token_expires_at","inventory_observed_at","token_revoked_at","observed_at",
            "metadata_token_revoked","revocation_http_status","provider_request_ids"}
    require(isinstance(record,dict) and set(record)==fields and record["schema"]==METADATA_INVENTORY_SCHEMA
            and same(record["app"],identity) and same(record["organization"],{"login":ORG,"id":ORG_ID})
            and record["source"]==METADATA_SOURCE and record["repository_selection"]=="selected"
            and type(record["selected_count"]) is int and record["selected_count"]==1
            and same(record["selected_repositories"],[{"id":REPO_ID,"full_name":REPO}])
            and same(record["installation_permissions"],PERMISSIONS)
            and same(record["inventory_token_permissions"],{"metadata":"read"})
            and record["caller_repository_filter"] is False and record["complete_inventory"] is True
            and record["metadata_token_revoked"] is True
            and type(record["revocation_http_status"]) is int and record["revocation_http_status"]==204,
            "unfiltered metadata-only actual installation selection receipt differs")
    revisions=("installation_updated_at","installation_revision_before","installation_revision_after")
    clocks=("token_issued_at","token_expires_at","inventory_observed_at","token_revoked_at","observed_at")
    require(all(policy.timestamp(record[k])==record[k] for k in (*revisions,*clocks))
            and len({record[k] for k in revisions})==1,
            "metadata installation revision or timestamps differ")
    start,expiry,observed,revoked,finished=(when(record[k]) for k in clocks)
    require(when(record["installation_updated_at"])<=start<=observed<=revoked<=finished<=clock()
            and revoked<expiry<=start+timedelta(minutes=65)
            and 0<=(clock()-observed).total_seconds()<=INSTALLATION_MAX_AGE_SECONDS,
            "metadata-only inventory is stale, expired, unrevoked or inconsistent")
    requests=record["provider_request_ids"]
    require(isinstance(requests,dict) and set(requests)=={"app","install","repo_install","token","inventory",
                                                        "install_recheck","revocation"}
            and all(isinstance(v,str) and 0<len(v)<=256 for v in requests.values())
            and len(set(requests.values()))==len(requests),
            "metadata-only actual provider request identities missing or mixed")
    return record


def metadata_selection_record(receipt,identity,clock=now_utc):
    """Closed v2 founder-certifiable envelope for actual metadata API evidence."""
    validate_metadata_inventory(receipt,identity,clock)
    return {"schema":INSTALLATION_METADATA_SCHEMA,"app":identity,
            "organization":{"login":ORG,"id":ORG_ID},
            "required_reviewer":{"login":accounts.FOUNDER_LOGIN,"id":accounts.FOUNDER_ID},
            "source":METADATA_SOURCE,"repository_selection":"selected",
            "selected_repositories":receipt["selected_repositories"],"permissions":PERMISSIONS,
            "installation_updated_at":receipt["installation_updated_at"],"observed_at":receipt["inventory_observed_at"],
            "evidence_sha256":policy.digest(receipt),"metadata_inventory":receipt}


def qualify_metadata_selection(identity,key_file,*,jwt=jwt_for_key,jwt_transport=JwtTransport,
                               metadata_transport=MetadataInventoryTransport,clock=now_utc):
    """Actual complete installation list, no caller repo narrowing or write grant.

    Independent operator can retain the sanitized envelope/digest. A new
    authenticated founder scope certificate is still required by enroll().
    """
    validate_app(identity)
    auth=jwt_transport(jwt(key_file,identity["id"]),identity)
    install_path=f"app/installations/{identity['installation_id']}"
    app,app_meta=auth.request("app")
    install,inst_meta=auth.request(install_path)
    target,target_meta=auth.request(f"repos/{REPO}/installation")
    validate_installation(app,install,identity)
    validate_installation(app,target,identity)
    revision=policy.timestamp(install["updated_at"])
    require(revision==policy.timestamp(target["updated_at"]), "actual installation revision differs")
    issued=clock()
    grant,token_meta=auth.request(install_path+"/access_tokens",method="POST",
                                  payload={"permissions":{"metadata":"read"}})
    inventory_auth=metadata_transport(grant["token"])
    try:
        require(positive_request_id(token_meta),"actual metadata token request identity absent")
        require(same(grant.get("permissions"),{"metadata":"read"}),
                "actual full selected inventory token is not metadata read-only")
        expires=when(grant["expires_at"])
        require(clock()<expires<=issued+timedelta(minutes=65),"unexpected metadata token lifetime")
        inventory,inventory_meta=inventory_auth.inventory()
        observed=clock()
        require(type(inventory.get("total_count")) is int and inventory["total_count"]==1
                and isinstance(inventory.get("repositories"),list) and len(inventory["repositories"])==1
                and inventory_meta.get("link") is None,
                "actual complete selected repository inventory not exact singleton")
        row=inventory["repositories"][0]
        require(row.get("id")==REPO_ID and row.get("full_name")==REPO
                and row.get("owner",{}).get("id")==ORG_ID,"actual installation selects other repository")
        after,after_meta=auth.request(install_path)
        validate_installation(app,after,identity)
        require(policy.timestamp(after["updated_at"])==revision,"actual installation revision changed during inventory")
    finally:
        revocation=inventory_auth.revoke()
        require(revocation["status"]==204,"metadata-only token revocation not confirmed")
        revoked=clock()
    result={"schema":METADATA_INVENTORY_SCHEMA,"app":identity,"organization":{"login":ORG,"id":ORG_ID},
            "source":METADATA_SOURCE,"repository_selection":"selected","selected_count":1,
            "selected_repositories":[{"id":row["id"],"full_name":row["full_name"]}],
            "installation_permissions":install["permissions"],"inventory_token_permissions":{"metadata":"read"},
            "caller_repository_filter":False,"complete_inventory":True,
            "installation_updated_at":revision,"installation_revision_before":revision,
            "installation_revision_after":policy.timestamp(after["updated_at"]),
            "token_issued_at":iso(issued),"token_expires_at":iso(expires),"inventory_observed_at":iso(observed),
            "token_revoked_at":iso(revoked),"observed_at":iso(clock()),"metadata_token_revoked":True,
            "revocation_http_status":revocation["status"],
            "provider_request_ids":{"app":app_meta["request_id"],"install":inst_meta["request_id"],
                "repo_install":target_meta["request_id"],"token":token_meta["request_id"],
                "inventory":inventory_meta["request_id"],"install_recheck":after_meta["request_id"],
                "revocation":revocation["request_id"]}}
    return metadata_selection_record(result,identity,clock)


def validate_selection_receipt(proof, identity, installation, clock=now_utc):
    """Cold owner-admin settings witness, NOT proof from a scoped token.

    A separate independent operator must actually observe the complete selected
    repository list in the authenticated owner administration interface, retain
    the private evidence, and have the founder certify its exact digest in an
    authenticated review on the isolated pilot. A local JSON assertion alone
    is insufficient. The operational token stays restricted to this one repo.
    V2 separately permits an exact metadata-only, unfiltered inventory token
    which must be revoked before the independently certified API receipt.
    """
    require(isinstance(proof, dict) and set(proof) == {"receipt", "pr", "review"},
            "missing independent owner settings proof")
    record = proof["receipt"]
    if isinstance(record,dict) and record.get("schema")==INSTALLATION_METADATA_SCHEMA:
        expected=metadata_selection_record(record.get("metadata_inventory"),identity,clock)
        require(same(record,expected) and bounded_id(proof["pr"]) and bounded_id(proof["review"])
                and record["installation_updated_at"]==policy.timestamp(installation.get("updated_at")),
                "actual metadata selection receipt or current installation revision differs")
        return record
    require(isinstance(record, dict) and set(record) == {
        "schema", "app", "organization", "observer", "source", "repository_selection",
        "selected_repositories", "permissions", "installation_updated_at", "observed_at", "evidence_sha256"}
        and record["schema"] == INSTALLATION_SCHEMA and same(record["app"], identity)
        and same(record["organization"], {"login": ORG, "id": ORG_ID})
        and same(record["observer"], {"login": accounts.FOUNDER_LOGIN, "id": accounts.FOUNDER_ID})
        and record["source"] == "authenticated_owner_installation_settings"
        and record["repository_selection"] == "selected"
        and same(record["selected_repositories"], [{"id": REPO_ID, "full_name": REPO}])
        and same(record["permissions"], PERMISSIONS)
        and policy.timestamp(record["installation_updated_at"]) == record["installation_updated_at"]
        and record["installation_updated_at"] == policy.timestamp(installation.get("updated_at"))
        and policy.timestamp(record["observed_at"]) == record["observed_at"]
        and isinstance(record["evidence_sha256"], str)
        and re.fullmatch(r"[0-9a-f]{64}", record["evidence_sha256"])
        and bounded_id(proof["pr"]) and bounded_id(proof["review"]),
        "owner settings witness does not prove exactly selected NewYou and current installation")
    observed = when(record["observed_at"])
    require(when(record["installation_updated_at"]) <= observed
            and 0 <= (clock() - observed).total_seconds() <= INSTALLATION_MAX_AGE_SECONDS,
            "owner settings readback is stale or predates current installation revision")
    return record


def authenticate_selection_receipt(api, proof, record, clock=now_utc):
    """Verify independent founder authority using actual provider review identity.

    The review certifies a private evidence digest, not key bytes or a token.
    This is cold qualification, not a claim about unobserved future settings.
    """
    pr = api.pr(proof["pr"])
    require(pr.get("number") == proof["pr"] and pr.get("base", {}).get("ref") == PILOT
            and accounts.pr_account(pr.get("user", {})) == accounts.AGENT_LOGIN,
            "installation witness is not anchored to an independent isolated pilot PR")
    for ref in (pr["head"], pr["base"]):
        require(ref.get("repo", {}).get("id") == REPO_ID and ref["repo"].get("full_name") == REPO,
                "installation authority PR is outside canonical repository")
    reviews = api.reviews(proof["pr"])
    wanted = [r for r in reviews if r.get("id") == proof["review"]]
    require(len(wanted) == 1, "authenticated installation receipt review absent")
    review = wanted[0]
    evidence_finished = record["metadata_inventory"]["observed_at"] if record["schema"] == INSTALLATION_METADATA_SCHEMA else record["observed_at"]
    require(review.get("user", {}).get("login") == accounts.FOUNDER_LOGIN
            and review.get("user", {}).get("id") == accounts.FOUNDER_ID
            and review.get("state") == "COMMENTED"
            and review.get("commit_id") == pr["head"]["sha"]
            and review.get("html_url") == f"https://github.com/{REPO}/pull/{proof['pr']}#pullrequestreview-{proof['review']}"
            and when(evidence_finished) <= when(review["submitted_at"]) <= clock(),
            "independent founder settings receipt review differs")
    expected = {"schema": INSTALLATION_ATTEST, "ticket": "WELL-571",
                "decision": "exact_selected_newyou_only", "receipt_sha256": policy.digest(record)}
    if record["schema"]==INSTALLATION_METADATA_SCHEMA:
        expected.update(schema=INSTALLATION_METADATA_ATTEST,source=METADATA_SOURCE)
    require(same(q.strict_json(review["body"]), expected),
            "founder does not certify exact private owner settings receipt")
    require(not any(r.get("user", {}).get("id") == accounts.FOUNDER_ID
                    and r.get("id", 0) > proof["review"]
                    and (r.get("state") in ("CHANGES_REQUESTED", "DISMISSED")
                         or INSTALLATION_ATTEST_PREFIX in (r.get("body") or "")) for r in reviews),
            "later founder opinion supersedes owner settings receipt")


def read_private_selection(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
    with os.fdopen(fd, "rb") as stream:
        meta = os.fstat(stream.fileno())
        require(stat.S_ISREG(meta.st_mode) and meta.st_uid == os.getuid()
                and not meta.st_mode & 0o077 and meta.st_nlink == 1
                and 0 < meta.st_size <= 16384, "unsafe private owner settings receipt")
        raw = stream.read(16385)
    require(len(raw) == meta.st_size, "private owner settings receipt changed")
    return q.strict_json(raw.decode())


def enroll(identity, key_file, *, selection, jwt=jwt_for_key, jwt_transport=JwtTransport, transport=Transport, clock=now_utc):
    """Mint a repo-scoped installation token directly from the verified App.

    No personal token, credential fallback, broader installation scope or
    provider mutation except minting the short-lived installation token.
    """
    validate_app(identity)
    app_auth = jwt_transport(jwt(key_file, identity["id"]),identity)
    app = app_auth.json("app")
    install = app_auth.json(f"app/installations/{identity['installation_id']}")
    specific = app_auth.json(f"repos/{REPO}/installation")
    validate_installation(app, install, identity)
    validate_installation(app, specific, identity)
    registered = validate_selection_receipt(selection, identity, install, clock)
    validate_selection_receipt(selection, identity, specific, clock)
    raw = app_auth.json(f"app/installations/{identity['installation_id']}/access_tokens",
                        method="POST", payload={"repository_ids": [REPO_ID], "permissions": PERMISSIONS})
    validate_permissions(raw.get("permissions"))
    expiry = when(raw.get("expires_at"))
    require(clock() + timedelta(minutes=10) < expiry <= clock() + timedelta(minutes=65),
            "invalid short-lived installation token window")
    api = Provider(transport(raw["token"]), identity, expiry, clock)
    repos = api.api("installation/repositories?per_page=100")
    require(type(repos.get("total_count")) is int and repos["total_count"] == 1
            and isinstance(repos.get("repositories"), list) and len(repos["repositories"]) == 1
            and repos["repositories"][0].get("id") == REPO_ID
            and repos["repositories"][0].get("full_name") == REPO,
            "installation token is not restricted to the canonical repository")
    authenticate_selection_receipt(api, selection, registered, clock)
    # Recheck the actual App installation revision after founder evidence.
    reread = app_auth.json(f"app/installations/{identity['installation_id']}")
    validate_installation(app, reread, identity)
    validate_selection_receipt(selection, identity, reread, clock)
    return api


class Provider:
    """Actual App-scoped read-only provider plus its narrowly owned check writes."""

    def __init__(self, transport, identity, expiry, clock=now_utc):
        self.transport, self.identity, self.expiry, self.clock = transport, validate_app(identity), expiry, clock

    def valid(self):
        require(self.clock() + timedelta(seconds=10) < self.expiry, "private installation token is expiring")

    def api(self, path):
        self.valid()
        return self.transport.json(path)

    def get(self, path):
        return self.api(f"repos/{REPO}/{path}" if path else f"repos/{REPO}")

    def fresh(self, path):
        self.valid()
        raw = self.transport.raw("--include", "-H", "Cache-Control: no-cache, max-age=0",
                                 "-H", "Pragma: no-cache", f"repos/{REPO}/{path}" if path else f"repos/{REPO}")
        return policy.checked_http_json(raw, now=self.clock())

    def pages(self, path):
        self.valid()
        result = decode(self.transport.raw("--paginate", "--slurp", f"repos/{REPO}/{path}"))
        require(isinstance(result, list) and all(isinstance(page, list) for page in result),
                "incomplete provider page inventory")
        return [row for page in result for row in page]

    def queue(self):
        self.valid()
        result = decode(self.transport.raw("graphql", "-f", "query=" + q.MEMBERSHIP_QUERY,
                                          "-f", "owner=" + ORG, "-f", "name=NewYou", "-f", "branch=" + PILOT))
        require(not result.get("errors"), "actual App native membership query unavailable")
        repo = result["data"]["repository"]
        require(repo.get("databaseId") == REPO_ID and repo.get("nameWithOwner") == REPO
                and "mainQueue" in repo and repo["mainQueue"] is None,
                "provider repository or main queue differs")
        queue=repo["mergeQueue"]
        q.membership_entries(queue,allow_empty=True)
        return queue

    def ref(self, ref):
        require(q.ref_name(ref), "invalid exact provider ref")
        obj = self.get(f"git/ref/{quote(ref, safe='/')}")
        require(obj.get("ref") == "refs/" + ref and obj["object"]["type"] == "commit"
                and q.valid_sha(obj["object"]["sha"]), "actual exact named ref differs")
        return obj["object"]["sha"]

    def run(self, run):
        return self.get(f"actions/runs/{run}")

    def runs(self, group):
        return self.get("actions/workflows/foundation-integrity.yml/runs?"
                        f"event=merge_group&head_sha={group}&per_page=100")

    def active_jobs(self, run, attempt):
        require(bounded_id(run) and bounded_id(attempt), "invalid active native attempt selector")
        return self.fresh(f"actions/runs/{run}/attempts/{attempt}/jobs?per_page=100")

    def active_job_check(self, ident):
        require(bounded_id(ident), "invalid native active job check selector")
        return self.fresh(f"check-runs/{ident}")

    def commit(self, sha):
        require(q.valid_sha(sha), "invalid provider commit selector")
        value = self.get(f"commits/{sha}")
        require(value.get("sha") == sha, "actual immutable provider commit mismatch")
        return value

    def pr(self, number):
        require(bounded_id(number), "invalid pilot PR selector")
        return self.get(f"pulls/{number}")

    def reviews(self, number):
        return self.pages(f"pulls/{number}/reviews?per_page=100")

    def files(self, number):
        return self.pages(f"pulls/{number}/files?per_page=100")

    def logs(self, ident):
        self.valid()
        require(bounded_id(ident), "invalid hosted job selector")
        return self.transport.raw("--allow-escape-sequences", f"repos/{REPO}/actions/jobs/{ident}/logs").decode()

    def archive(self, ident):
        self.valid()
        require(bounded_id(ident), "invalid provider artifact selector")
        return self.transport.raw(f"repos/{REPO}/actions/artifacts/{ident}/zip")

    def rules(self, queue_id, app_id):
        require(app_id == self.identity["id"], "policy authority App identity differs")
        repo = self.fresh("")
        main = self.fresh("branches/main")
        main_rule = self.fresh(f"rulesets/{policy.MAIN_ID}?includes_parents=true")
        main_effective = self.fresh("rules/branches/main")
        pilot = self.fresh(f"branches/{PILOT}")
        effective = self.fresh(f"rules/branches/{PILOT}")
        candidates = [row for row in effective if row.get("type") == "merge_queue"]
        require(len(candidates) == 1 and bounded_id(candidates[0].get("ruleset_id"))
                and candidates[0]["ruleset_id"] != policy.MAIN_ID, "missing exact dedicated native rule")
        rule = self.fresh(f"rulesets/{candidates[0]['ruleset_id']}?includes_parents=true")
        require(rule["id"] == candidates[0]["ruleset_id"], "wrong dedicated rule")
        owners = self.get(f"contents/.github/CODEOWNERS?ref={PILOT}")
        require(owners.get("encoding") == "base64"
                and base64.b64decode(owners["content"]).decode() == accounts.CODEOWNERS,
                "pilot CODEOWNERS differs")
        return policy.capture_broker(repo, main, main_rule, main_effective, pilot, rule,
                                     effective, queue_id, authority_app_id=app_id)

    def checks(self, group):
        require(q.valid_sha(group), "invalid group for actual App checks")
        params = urlencode({"check_name": AUTHORITY, "filter": "all", "per_page": 100})
        value = self.get(f"commits/{group}/check-runs?{params}")
        rows = value.get("check_runs")
        require(isinstance(rows, list) and type(value.get("total_count")) is int
                and value["total_count"] == len(rows) <= 100
                and len({row["id"] for row in rows}) == len(rows),
                "incomplete actual authority check inventory")
        return rows

    def create_check(self, payload):
        require(set(payload) == {"name", "status", "external_id", "details_url", "output", "head_sha", "started_at"}
                and payload.get("name") == AUTHORITY and payload.get("status") == "in_progress"
                and q.valid_sha(payload.get("head_sha")) and payload["external_id"].startswith(EXTERNAL_PREFIX),
                "only the exact private authority in-progress check may be created")
        self.valid()
        return self.transport.json(f"repos/{REPO}/check-runs", method="POST", payload=payload)

    def update_check(self, ident, payload):
        require(bounded_id(ident) and payload.get("name") == AUTHORITY
                and payload.get("external_id", "").startswith(EXTERNAL_PREFIX)
                and payload.get("status") in ("in_progress", "completed")
                and (set(payload) == {"name", "status", "external_id", "completed_at", "conclusion", "output"}
                     and payload.get("conclusion") in ("success", "failure") if payload["status"] == "completed"
                     else set(payload) == {"name", "status", "external_id", "details_url", "output"}),
                "only exact owned authority check state may be updated")
        self.valid()
        return self.transport.json(f"repos/{REPO}/check-runs/{ident}", method="PATCH", payload=payload)


    def create_prequeue_check(self, payload):
        from tools import merge_group_prequeue as prequeue
        prequeue.validate_write_payload(payload, True)
        self.valid()
        return self.transport.json(f"repos/{REPO}/check-runs", method="POST", payload=payload)

    def update_prequeue_check(self, ident, payload):
        from tools import merge_group_prequeue as prequeue
        require(bounded_id(ident), "invalid exact ordinary prequeue check id")
        prequeue.validate_write_payload(payload, False)
        self.valid()
        return self.transport.json(f"repos/{REPO}/check-runs/{ident}", method="PATCH", payload=payload)


def commit_tuple(api, sha):
    record = api.commit(sha)
    tree, parents = record["commit"]["tree"]["sha"], [r["sha"] for r in record["parents"]]
    require(record["sha"] == sha and q.valid_sha(tree) and all(q.valid_sha(x) for x in parents),
            "actual immutable commit tuple differs")
    return sha, tree, parents


def leaves(api, tree):
    value = api.get(f"git/trees/{tree}?recursive=1")
    require(value.get("sha") == tree and value.get("truncated") is False, "incomplete actual Git tree")
    rows = unique_rows(value["tree"], "path")
    result = {}
    for path, row in rows.items():
        require(isinstance(path, str) and path and q.valid_sha(row.get("sha")),
                "invalid actual provider tree path")
        if row.get("type") == "tree":
            require(row["mode"] == "040000", "invalid provider directory mode")
        else:
            require(row.get("type") in ("blob", "commit") and row.get("mode") in
                    ("100644", "100755", "120000", "160000"), "unknown provider leaf mode")
            result[path] = (row["type"], row["mode"], row["sha"])
    return result


def pilot_delta(api, node):
    """Require complete actual base→candidate leaves and exact source blob."""
    _, bt, _ = commit_tuple(api, node["base"])
    _, st, _ = commit_tuple(api, node["source_head"])
    _, ct, parents = commit_tuple(api, node["candidate"])
    require(ct == node["tree"] and parents == [node["base"], node["source_head"]],
            "actual pilot member parent/tree differs")
    before, after, source = leaves(api, bt), leaves(api, ct), leaves(api, st)
    added = set(after) - set(before)
    require(len(added) == 1 and all(after.get(path) == value for path, value in before.items()),
            "native member does not add exactly one file without modifying any other leaf")
    path = next(iter(added)); kind, mode, blob = after[path]
    require(q.PILOT_PATH.fullmatch(path) and kind == "blob" and mode == "100644"
            and source.get(path) == after[path], "actual native pilot source/blob is outside restricted TEST addition")
    return path, blob


def validate_binding(value, app_id):
    return q.validate_binding_with_policy(value, GROUP_KIND,
                                          lambda witness: policy.validate_broker_policy(witness, app_id))


def verify_public(witness, observed, app_id):
    return policy.verify_broker_policy(witness, observed, app_id)


def run_record(api, run, group, completed):
    require(bounded_id(run) and q.valid_sha(group), "invalid actual native run selectors")
    record = api.run(run)
    require(q.exact_group_run(record, group) and record["id"] == run,
            "not an actual exact merge_group workflow")
    if completed:
        require((record["status"], record["conclusion"]) == ("completed", "success"),
                "actual native workflow is not at the requested authority phase")
        external.latest_group_run(api, record)
    else:
        require(record["status"] in q.ACTIVE_RUN_STATES and record["conclusion"] is None,
                "actual native workflow is not at the requested authority phase")
        external.latest_group_run(api, record, active=True)
    branch = record["head_branch"]
    require(q.pilot_group_ref("refs/heads/" + branch)
            and api.ref("heads/" + branch) == group, "native generated group ref moved or differs")
    return record


def event_from_run(api, record):
    group = record["head_sha"]
    _, tree, parents = commit_tuple(api, group)
    require(len(parents) == 2 and len(set(parents)) == 2, "native group must have exact ordered parents")
    return {"schema": EVENT_SCHEMA, "action": "checks_requested", "event": "merge_group",
            "repository": REPO, "repository_id": REPO_ID, "head_repository_id": REPO_ID,
            "sha": group, "head": group, "tree": tree, "event_base": parents[0],
            "base_ref": PILOT, "group_ref": "refs/heads/" + record["head_branch"],
            "run": record["id"], "attempt": record["run_attempt"], "parents": parents,
            "run_started_at": policy.timestamp(record["run_started_at"])}


def authenticate_event(api, record, clock=now_utc):
    """Authenticate actual runner-produced event identity while route waits."""
    run, attempt, group = record["id"], record["run_attempt"], record["head_sha"]
    jobs_r = api.get(f"actions/runs/{run}/attempts/{attempt}/jobs?per_page=100")
    jobs = unique_rows(jobs_r["jobs"], "name")
    require(jobs_r["total_count"] == len(jobs), "incomplete genuine group job cohort")
    job = jobs[external.ROUTE]
    require(job["run_id"] == run and job["run_attempt"] == attempt and job["head_sha"] == group
            and job.get("labels") == ["ubuntu-latest"] and job.get("runner_group_name") == "GitHub Actions"
            and isinstance(job.get("runner_name"), str) and bool(job["runner_name"])
            and job.get("status") in ("in_progress", "completed")
            and (job.get("conclusion") is None if job["status"] == "in_progress" else job.get("conclusion") == "success"),
            "actual queue event upload has wrong route job/runner/attempt")
    ck = api.get(f"check-runs/{job['id']}")
    require(ck["id"] == job["id"] and ck["app"]["id"] == ACTIONS_APP and ck["head_sha"] == group
            and ck["check_suite"]["id"] == record["check_suite_id"] and ck["name"] == external.ROUTE,
            "event route does not belong to actual GitHub Actions producer")
    # The actual producer is intentionally still in progress while waiting
    # for the authority; require the upload step itself to be completed.
    steps = unique_rows(job["steps"], "name")
    upload = steps.get(ROUTE_UPLOAD, {})
    require(upload.get("status") == "completed" and upload.get("conclusion") == "success",
            "genuine event identity upload step has not succeeded")
    artifacts_r = api.get(f"actions/runs/{run}/artifacts?per_page=100")
    artifacts = unique_rows(artifacts_r["artifacts"], "name")
    require(artifacts_r["total_count"] == len(artifacts), "incomplete actual event artifact inventory")
    art = artifacts[f"queue-event-{run}-{attempt}"]
    origin = art["workflow_run"]
    require(bounded_id(art["id"]) and art["expired"] is False
            and type(art["size_in_bytes"]) is int and 0 < art["size_in_bytes"] <= MAX_EVENT_ZIP
            and isinstance(art["digest"], str) and art["digest"].startswith("sha256:")
            and policy.SHA256.fullmatch(art["digest"][7:])
            and origin["id"] == run and origin["head_sha"] == group
            and origin["repository_id"] == origin["head_repository_id"] == REPO_ID
            and origin.get("head_branch") == record["head_branch"],
            "event artifact origin/digest differs")
    created = when(art["created_at"])
    require(when(job["started_at"]) <= created <= clock() + timedelta(seconds=2)
            and (job["status"] != "completed" or created <= when(job["completed_at"])),
            "event artifact outside genuine route producer window")
    raw = api.archive(art["id"])
    require(len(raw) == art["size_in_bytes"] and hashlib.sha256(raw).hexdigest() == art["digest"][7:],
            "genuine event artifact bytes differ")
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        infos = z.infolist()
        require(len(infos) == 1 and infos[0].filename == "event.json" and not infos[0].is_dir()
                and not infos[0].flag_bits & 1 and infos[0].file_size <= MAX_EVENT_ZIP,
                "unexpected or unbounded genuine event archive")
        event = decode(z.read("event.json"))
    contract.validate_event(event)
    require(same(event, event_from_run(api, record)),
            "real event/checkout artifact differs from actual provider run/ref/parents")
    if record["status"] in q.ACTIVE_RUN_STATES:
        active = q.active_job_observation(record, api)
        contract.verify_event(event, record, commit_tuple(api, group), active)
    return event, {"id": art["id"], "sha256": art["digest"][7:]}


def collect_begin(api, event, identity):
    app_id = identity["id"]
    group, start = event["sha"], when(event["run_started_at"])
    root = api.ref("heads/" + PILOT)
    nodes = q.merge_spine(root, commit_tuple(api, group), lambda sha: commit_tuple(api, sha))
    queue = api.queue()
    ordered = q.membership_entries(queue)
    require(len(ordered) >= len(nodes), "actual queue lacks the ordered native group")
    observed = api.rules(queue["id"], app_id)
    pairs = [
        q.member_evidence_with_policy(node, row, api, start, observed, SCOPE,
                                      lambda w, o: verify_public(w, o, app_id),
                                      change=lambda node: pilot_delta(api, node),
                                      commit_tree=lambda sha: commit_tuple(api, sha))
        for node, row in zip(nodes, ordered)
    ]
    certified = pairs[0][1]
    require(all(same(w, certified) for _, w in pairs), "mixed actual broker policy scope")
    base_identity = {k: event[k] for k in ("event", "repository", "repository_id", "head_repository_id",
                                          "sha", "head", "tree", "event_base", "base_ref", "group_ref", "run", "attempt")}
    return validate_binding({**base_identity, "kind": GROUP_KIND, "base": root, "queue_id": queue["id"],
                             "entries": [row for row, _ in pairs], "policy": certified}, app_id)


def recheck_member_reviews(api, rows, landed, start, observed, certified, app_id):
    """Fresh exact hold/review reads near completion, after heavier tree work."""
    for i, expected in enumerate(rows):
        pr = api.pr(expected["pr"])
        source, base = pr["head"], pr["base"]
        require(pr.get("number") == expected["pr"] and pr.get("draft") is False
                and source.get("sha") == expected["source_head"] and source.get("ref") == expected["source_ref"]
                and base.get("ref") == PILOT and accounts.pr_account(pr.get("user", {})) == expected["author"]
                and ((i < landed and pr.get("state") == "closed" and pr.get("merged") is True
                      and pr.get("merge_commit_sha") == expected["candidate"])
                     or (i >= landed and pr.get("state") == "open" and pr.get("merged") is False)),
                "late actual pilot PR identity or state changed")
        for repo in (source["repo"], base["repo"]):
            require(repo.get("id") == REPO_ID and repo.get("full_name") == REPO,
                    "late actual PR repository changed")
        q.no_hold(pr)
        reviews = api.reviews(expected["pr"])
        approval = q.ci_attestation.verify_native_review(pr, reviews)
        scope, plane, scope_sha, witness = q.scope_review_with_policy(
            pr, reviews, expected, expected["path"], expected["blob"], approval, start, observed, SCOPE,
            lambda w, o: verify_public(w, o, app_id))
        require(approval["id"] == expected["approval_review"] and scope == expected["scope_review"]
                and plane == expected["plane_decision"] and scope_sha == expected["scope_sha256"]
                and same(witness, certified), "late actual review, hold or scope changed")


def snapshot_age(started, monotonic_started, clock, monotonic):
    """Reject a slow or clock-skewed snapshot, never label old reads fresh."""
    elapsed, wall = monotonic() - monotonic_started, (clock() - started).total_seconds()
    require(0 <= elapsed <= MAX_AUTHORITY_READ_SECONDS and 0 <= wall <= MAX_AUTHORITY_READ_SECONDS,
            "whole native authority collection exceeded freshness budget")


def live_observation(api, binding, identity, completed, clock=now_utc, monotonic=time.monotonic):
    """Actual live queue, reviews, immutable trees and fresh policy recheck.

    Returns real ordered active rows. Does not infer membership from event
    names, source PR numbers or stale initial transcripts.
    """
    observed_start, mono_start = clock(), monotonic()
    app_id = identity["id"]
    validate_binding(binding, app_id)
    record = run_record(api, binding["run"], binding["sha"], completed)
    require(record["run_attempt"] == binding["attempt"], "native attempt changed")
    start = when(record["run_started_at"])
    current = api.ref("heads/" + PILOT)
    rows = binding["entries"]
    roots = [binding["base"], *(row["candidate"] for row in rows[:-1])]
    require(current in roots, "current pilot target outside exact bound proper prefix")
    landed = roots.index(current)
    queue = api.queue()
    require(queue.get("id") == binding["queue_id"], "actual native queue changed")
    ordered = q.membership_entries(queue)
    observed = api.rules(queue["id"], app_id)
    certified = verify_public(binding["policy"], observed, app_id)
    verifier = lambda w, o: verify_public(w, o, app_id)
    for row in rows[:landed]:
        q.verify_landed_with_policy(row, api, start, observed, certified, SCOPE, verifier)
        _, tree, parents = commit_tuple(api, row["candidate"])
        require(tree == row["tree"] and parents == [row["base"], row["source_head"]],
                "actual landed prefix commit changed")
    remaining = rows[landed:]
    require(len(ordered) >= len(remaining), "active native queue member removed")
    for expected, actual in zip(remaining, ordered):
        node = {k: expected[k] for k in ("candidate", "tree", "base", "source_head")}
        found, witness = q.member_evidence_with_policy(
            node, actual, api, start, observed, SCOPE, verifier,
            change=lambda node: pilot_delta(api, node), commit_tree=lambda sha: commit_tuple(api, sha))
        require(same(witness, certified) and found["position"] == expected["position"] - landed,
                "live authority member order or scope changed")
        found["position"] = expected["position"]
        require(same(found, expected), "live native member identity/review differs")
    # Re-read actual provider membership and rule revisions immediately before
    # returning a fresh complete observation. No cached prior observation.
    final = api.queue()
    require(final.get("id") == binding["queue_id"], "queue changed during live authority read")
    final_rows = q.membership_entries(final)
    require(len(final_rows) >= len(remaining), "active native member disappeared")
    active = []
    for expected, actual in zip(remaining, final_rows):
        node = {k: expected[k] for k in ("candidate", "tree", "base", "source_head")}
        pr = q.member_row(actual, node)
        require(pr["number"] == expected["pr"] and actual["id"] == expected["entry_id"]
                and actual["position"] == expected["position"] - landed,
                "actual final queue identity/order differs")
        active.append({"entry_id": actual["id"], "pr": pr["number"], "position": actual["position"],
                       "source_head": pr["headRefOid"], "base": actual["baseCommit"]["oid"],
                       "candidate": actual["headCommit"]["oid"]})
    final_policy = api.rules(final["id"], app_id)
    verify_public(certified, final_policy, app_id)
    require(api.ref("heads/" + PILOT) == current
            and api.ref(binding["group_ref"].removeprefix("refs/")) == binding["sha"],
            "native target/group ref moved during authority read")
    fresh = run_record(api, binding["run"], binding["sha"], completed)
    require(fresh["run_attempt"] == binding["attempt"] and fresh["run_started_at"] == record["run_started_at"],
            "actual latest native group changed during authority read")
    recheck_member_reviews(api, rows, landed, start, final_policy, certified, app_id)
    prefix = [row["candidate"] for row in rows[:landed]]
    require(same(active, contract.active_members(binding, prefix)),
            "actual live active entries differ from immutable ordered membership")
    snapshot_age(observed_start, mono_start, clock, monotonic)
    # Timestamp oldest provider read, never the end of collection. The same
    # authenticated worker TTL now includes real provider collection time.
    return {"binding": binding, "status": "verified", "current_base": current,
            "landed_prefix": prefix}, iso(observed_start)


def witnessed_event(api, run, group, completed, clock=now_utc):
    record = run_record(api, run, group, completed)
    event, artifact = authenticate_event(api, record, clock)
    return record, event, artifact


def authenticate_foundation(api, binding, event, clock=now_utc):
    """Independently reauthenticate the actual v3 Foundation cohort/artifacts.

    The existing raw-coverage verifier is a pure consumer of present same-
    attempt evidence. Do not invoke its v2 result/approval route or invent a
    PR/merge_group pair. The v3 completion contract validates final broker proof.
    """
    group, run = binding["sha"], binding["run"]
    record, jobs, artifacts = external.provider_run(api, run, group, "success")
    require(record["run_attempt"] == binding["attempt"]
            and record["head_branch"] == binding["group_ref"].removeprefix("refs/heads/")
            and policy.timestamp(record["run_started_at"]) == event["run_started_at"],
            "actual Foundation group/attempt differs from immutable admission")
    suffix = f"{run}-{record['run_attempt']}"
    external.checkout_jobs(api, binding, jobs, True)
    step_passed(jobs, external.ROUTE, external.ROUTE_UPLOAD)
    step_passed(jobs, FOUNDATION, "Recheck named refs before reporting a current pair")
    step_passed(jobs, FOUNDATION, external.FINAL_UPLOAD)
    initial_raw, initial_art = external.artifact(api, record, jobs, artifacts, f"queue-binding-{suffix}",
                                                 external.ROUTE, ("binding.json",))
    initial = decode(initial_raw["binding.json"])
    require(same(initial, binding), "authentic route binding differs from App admission")
    final_raw, final_art = external.artifact(api, record, jobs, artifacts, f"queue-integration-{suffix}",
                                            FOUNDATION, ("queue.json",))
    final = decode(final_raw["queue.json"])
    require(isinstance(final, dict) and same(final.get("binding"), binding)
            and final.get("status") == "verified", "authentic Foundation final binding differs")
    coverage = external.verify_coverage(api, binding, record, jobs, artifacts)
    archive_proof = [initial_art, final_art, *coverage.pop("artifacts")]
    # Independently authenticate the raw assigned shard(s) containing every
    # pilot member, not just the unchanged complete aggregate.
    plan_bytes, _ = external.artifact(api, record, jobs, artifacts,
                                      f"application-evidence-plan-attempt-{binding['attempt']}",
                                      external.PLAN, ("plan.json", "job.json", "events.jsonl"), binding)
    plan = decode(plan_bytes["plan.json"])
    inv, _, _ = external.ci.observe([decode(line) for line in plan_bytes["events.jsonl"].splitlines()],
                                     "discover", plan["seed"])
    require(Counter(map(tuple, plan["identities"])) == inv, "actual group ordinary inventory changed")
    member_paths = {e["path"] for e in binding["entries"]}
    proven = set()
    for n, files in enumerate(plan["shards"], 1):
        relevant = member_paths.intersection(files)
        if not relevant:
            continue
        raw, art = external.artifact(api, record, jobs, artifacts,
                                     f"application-evidence-{n}-attempt-{binding['attempt']}",
                                     external.ci.CAPACITY + f"Test shard {n}",
                                     ("job.json", "events.jsonl"), binding)
        observed, _, _ = external.ci.observe_shard([decode(line) for line in raw["events.jsonl"].splitlines()],
                                                  plan["seed"], inv, files, n)
        for path in relevant:
            identities = [key for key in inv if key[0] == path]
            require(identities and all(observed[key] == 1 for key in identities)
                    and path not in proven, "actual pilot member test not executed exactly once")
            proven.add(path)
        archive_proof.append(art)
    require(proven == member_paths, "raw assigned pilot member execution evidence missing")
    require(type(coverage["tests"]) is int and coverage["tests"] > 0 and coverage["studio"] == 17,
            "actual authenticated coverage incomplete")
    check = api.get(f"check-runs/{jobs[FOUNDATION]['id']}")
    latest = run_record(api, run, group, True)
    require(same(latest, record), "Foundation run drifted after coverage verification")
    current_event, event_art = authenticate_event(api, latest, clock)
    require(same(current_event, event), "genuine route event changed after Foundation verification")
    archives = [event_art, *archive_proof]
    normalized = {"verdict": "complete", "binding_sha256": policy.digest(binding),
                  "run": run, "attempt": binding["attempt"], "ordinary_tests": coverage["tests"],
                  "studio_tests": coverage["studio"],
                  "coverage_sha256": policy.digest({"coverage": coverage, "artifacts": archives})}
    return latest, check, final, normalized, archives


def output_for(value):
    raw = compact(value)
    require(len(raw.encode()) <= MAX_SUMMARY, "authority machine witness too large")
    return {"title": contract.CHECK_TITLE, "summary": raw}


def exact_check_owner(row, identity, group):
    app = row.get("app", {})
    require(bounded_id(row.get("id")) and row.get("name") == AUTHORITY
            and row.get("head_sha") == group and type(app.get("id")) is int
            and app["id"] == identity["id"] and app.get("slug") == identity["slug"],
            "authority check has wrong App, group or context")
    # The provider's check-run App owner must be the known organization.
    validate_org(app.get("owner"))


def owned_authority(row, identity, group):
    """Verify immutable check ownership even if observation is now stale.

    This function is used solely to refresh/revoke exact existing checks. It
    never converts a stale prior observation into current green authority.
    """
    exact_check_owner(row, identity, group)
    summary = row.get("output", {}).get("summary")
    require(row.get("output", {}).get("title") == contract.CHECK_TITLE
            and isinstance(summary, str) and 0 < len(summary.encode()) <= MAX_SUMMARY,
            "missing bounded owned authority witness")
    result = q.strict_json(summary)
    if result.get("schema") == BEGIN_SCHEMA:
        authority = result
        require(row["status"] == "in_progress" and row.get("conclusion") is None
                and row.get("completed_at") is None, "inconsistent pending authority check")
    elif result.get("schema") in (FINAL_SCHEMA, FAILURE_SCHEMA):
        authority = result["authority"]
        expected = "success" if result["schema"] == FINAL_SCHEMA else "failure"
        fields = ({"schema", "authority", "completion", "foundation", "completed_at"}
                  if expected == "success" else {"schema", "authority", "reason", "completed_at"})
        require(set(result) == fields and policy.timestamp(result["completed_at"]) == result["completed_at"]
                and row["status"] == "completed" and row.get("conclusion") == expected
                and row.get("completed_at") is not None,
                "inconsistent terminal owned authority check")
        if expected == "success":
            decision, foundation = result["completion"], result["foundation"]
            require(set(decision) == {"status", "check_id", "binding_sha256", "foundation_check_id",
                                      "observation_sha256"}
                    and decision["status"] == "eligible_after_independent_live_verification"
                    and decision["check_id"] == row["id"]
                    and decision["binding_sha256"] == policy.digest(authority["binding"])
                    and decision["observation_sha256"] == authority["observation_sha256"]
                    and set(foundation) == {"run", "attempt", "check_id", "coverage", "artifacts"}
                    and foundation["run"] == authority["binding"]["run"]
                    and foundation["attempt"] == authority["binding"]["attempt"]
                    and foundation["check_id"] == decision["foundation_check_id"],
                    "terminal authority conclusion is not bound to the original actual Foundation")
        else:
            require(result["reason"] == "actual_authority_unverified_or_superseded",
                    "unexpected authority failure disposition")
    else:
        raise ValueError("unknown owned check witness schema")
    contract.authority_shape(authority, identity)
    require(authority["binding"]["sha"] == group
            and row["external_id"] == contract.external_id(authority["binding"]),
            "owned check external admission identity differs")
    return {"check_id": row["id"], "external_id": row["external_id"], "authority": authority}, result


def sole_check(api, identity, group, optional=False):
    rows = api.checks(group)
    require(isinstance(rows, list) and len(rows) <= 1, "missing/duplicate/mixed authority checks")
    if not rows:
        require(optional, "no actual authority check")
        return None
    exact_check_owner(rows[0], identity, group)
    return rows[0]


def check_payload(authority, event, status="in_progress", conclusion=None, completed_at=None):
    group = event["sha"]
    p = {"name": AUTHORITY, "status": status,
         "external_id": contract.external_id(authority["binding"]),
         "details_url": f"https://github.com/{REPO}/actions/runs/{event['run']}",
         "output": output_for(authority)}
    if conclusion is None:
        require(status == "in_progress", "nonterminal check payload differs")
    else:
        require(status == "completed" and conclusion in ("success", "failure") and completed_at,
                "invalid terminal check update")
        p.update(conclusion=conclusion, completed_at=completed_at)
    return p


def verify_actual_pending(api, identity, event, clock=now_utc):
    row = sole_check(api, identity, event["sha"])
    return contract.verify_pending(row, identity, event, clock())


def failure_update(api, identity, group, owned_row, clock=now_utc, *, custody):
    """Revoke only this actual exact App's owned check; never any other check.

    If a completed-success update is disallowed by the provider, fail closed:
    the operator must reconcile/dequeue, not create a replacement green check.
    """
    actual = sole_check(api, identity, group)
    require(actual["id"] == owned_row["id"], "authority check changed before revocation")
    proof = custody.known(actual)
    if actual["status"] == "completed" and actual["conclusion"] == "failure":
        return {"status": "already_non_green", "check_id": actual["id"]}
    authority = proof["authority"]
    stamp = iso(clock())
    record = {"schema": FAILURE_SCHEMA, "authority": authority,
              "reason": "actual_authority_unverified_or_superseded", "completed_at": stamp}
    payload = {"name": AUTHORITY, "status": "completed", "conclusion": "failure",
               "external_id": proof["external_id"], "completed_at": stamp,
               "output": output_for(record)}
    try:
        api.update_check(actual["id"], payload)
    except (OSError, ValueError):
        pass  # ambiguous response: reconcile actual check, never repeat write
    after = sole_check(api, identity, group)
    got, doc = owned_authority(after, identity, group)
    require(got["check_id"] == proof["check_id"] and same(doc, record)
            and after["status"] == "completed" and after["conclusion"] == "failure",
            "authority failure/revocation not confirmed by provider")
    return {"status": "non_green", "check_id": after["id"]}


FAILURE_DIAGNOSTIC_SCHEMA = "newyou-queue-authority-first-failure/v1"
DIAGNOSTIC_STAGES = frozenset((
    "enrollment", "watch_custody", "watch_terminal_readback", "watch_run", "watch_latest",
    "watch_heartbeat", "watch_finish", "watch_sleep", "watch_timeout",
    "begin_custody", "begin_event", "begin_membership", "begin_observation",
    "begin_create", "begin_confirm",
    "heartbeat_custody", "heartbeat_prior", "heartbeat_event", "heartbeat_observation",
    "heartbeat_contract", "heartbeat_recheck", "heartbeat_update", "heartbeat_readback",
    "finish_custody", "finish_terminal_readback", "finish_prior", "finish_foundation",
    "finish_post_observation", "finish_contract", "finish_final_observation",
    "finish_green", "finish_readback",
))
# Exact literal guards from the reviewed authority/active-job/transport code.
# A digest is retained only for those fixed source messages, never an unknown
# exception, provider response, token, or untrusted payload.
DIAGNOSTIC_GUARDS = {
    "provider_transport": (
        "private provider request unavailable", "private provider request failed; reconcile readback",
        "private Bearer provider request unavailable; reconcile readback",
        "provider evidence unavailable", "private installation token is expiring",
        "actual App native membership query unavailable",
    ),
    "provider_http_freshness": (
        "fresh provider response missing or oversized", "fresh provider response missing HTTP metadata",
        "fresh provider response is not HTTP 200", "provider response not positively private/fresh",
        "provider response has cached age", "provider response missing Date",
        "provider response Date stale or clock differs", "malformed fresh provider header",
        "duplicate fresh provider response field", "ambiguous fresh provider headers",
        "nonfinite fresh provider value",
    ),
    "run_identity": (
        "invalid actual native run selectors", "not an actual exact merge_group workflow",
        "actual native workflow is not at the requested authority phase", "native generated group ref moved or differs",
        "current actual native group run/attempt differs", "native group run is superseded or latest-run evidence incomplete",
        "native run immutable identity changed", "actual native run/attempt superseded",
        "actual native run is no longer eligible", "selected group run or attempt is superseded or unavailable",
        "incomplete or mixed latest exact group run inventory", "native attempt changed",
        "actual latest native group changed during authority read",
    ),
    "active_job": (
        "actual native run is not in an eligible active phase",
        "active native run requires an authenticated assigned job",
        "native active job or authentic Actions check differs from exact run/attempt",
        "native exact attempt job inventory is incomplete or mixed",
        "native aggregate active status lacks the required assigned job",
    ),
    "event_artifact": (
        "incomplete genuine group job cohort", "actual queue event upload has wrong route job/runner/attempt",
        "event route does not belong to actual GitHub Actions producer",
        "genuine event identity upload step has not succeeded", "incomplete actual event artifact inventory",
        "event artifact origin/digest differs", "event artifact outside genuine route producer window",
        "genuine event artifact bytes differ", "real event/checkout artifact differs from actual provider run/ref/parents",
        "unexpected or unbounded genuine event archive", "genuine route event differs from actual native run",
        "genuine route event differs from actual native commit", "actual event changed while refreshing authority",
    ),
    "native_membership": (
        "actual queue lacks the ordered native group", "current pilot target outside exact bound proper prefix",
        "actual native queue changed", "active native queue member removed", "queue changed during live authority read",
        "active native member disappeared", "native target/group ref moved during authority read",
        "actual live active entries differ from immutable ordered membership", "actual landed prefix commit changed",
        "live authority member order or scope changed", "live native member identity/review differs",
        "actual final queue identity/order differs", "native target/membership changed after final authority observation",
    ),
    "scope_review_policy": (
        "mixed actual broker policy scope", "late actual pilot PR identity or state changed",
        "late actual review, hold or scope changed", "late actual PR repository changed",
        "pilot scope must be the independent authenticated founder administrator", "pilot scope review absent",
        "pilot scope review must precede the current exact counterpart approval", "scope review and approval must precede the actual group run",
        "newer scope or hold supersedes member", "missing owner-authorized pilot Plane decision",
        "admin scope predates the current provider policy revision", "pilot eligibility scope is not exact or asks to waive another gate",
        "live pilot PR identity/head/target differs", "isolated pilot source must be independently founder-reviewed JC-Agents",
        "source head is not signed by the authenticated PR author", "pilot PR source references moved",
        "fork or wrong PR repository", "broker admin full native configuration scope is stale or public/effective protection differs",
    ),
    "observation_freshness": (
        "whole native authority collection exceeded freshness budget",
        "broker observation stale, future or predates actual run",
        "authority observation sequence or landed prefix regressed", "same observation sequence was edited",
        "new observation lacks a newer actual time", "immutable broker admission changed",
        "broker observation timestamps not canonical", "broker observation identity or digest differs",
        "broker observed membership or ordered landed prefix differs",
    ),
    "owned_check": (
        "authority appeared before create", "authority appeared after durable creation intent",
        "actual pending App response differs from immutable admission", "actual owned check changed before custody confirmation",
        "existing check is terminal or prior admission requires explicit saved custody",
        "authority check changed", "authority not in progress", "authority observation changed before refresh",
        "authority witness has wrong schema or App identity", "immutable broker admission digest differs",
        "authority check is not the exact in-progress provider App check",
        "authority check lacks bounded machine-readable witness", "authority check external identity differs",
        "authority check start time differs", "missing, mixed or ambiguous exact authority check",
        "durable check changed before refresh", "actual refreshed App response differs",
        "terminal authority cannot be replayed as a new success", "pending App check changed before final success",
        "exact authority check changed at final green write", "durable exact authority observation changed before green write",
        "final App authority update not verified by actual provider", "authority check changed before revocation",
        "authority failure/revocation not confirmed by provider",
    ),
    "foundation_completion": (
        "actual Foundation did not succeed", "Foundation superseded after fresh post-completion observation",
        "actual Foundation check changed before authority completion", "actual Foundation result drifted at final authority write",
        "missing exact Foundation final broker receipt", "Foundation final observed prefix differs",
        "exact Foundation group run has not completed green", "actual exact Foundation producer check is not green",
        "Foundation final authority observation predates its actual completion",
        "broker success requires a new fresh post-Foundation observation",
        "actual complete authenticated Foundation coverage is missing",
    ),
    "operator_timeout": ("authority operator time limit reached; group remains non-green",),
}


def diagnostic_category(error):
    """Closed category and optional digest of a KNOWN literal guard only."""
    if isinstance(error, (ValueError,)) and len(error.args) == 1 and type(error.args[0]) is str:
        for category, guards in DIAGNOSTIC_GUARDS.items():
            if error.args[0] in guards:
                return category, hashlib.sha256(error.args[0].encode()).hexdigest()
    if isinstance(error, (TimeoutError, subprocess.TimeoutExpired)):
        return "transport_timeout", None
    if isinstance(error, (OSError, subprocess.SubprocessError)):
        return "transport_or_io", None
    if isinstance(error, json.JSONDecodeError):
        return "unexpected_json_shape", None
    if isinstance(error, (KeyError, TypeError, AttributeError, IndexError)):
        return "unexpected_shape", None
    if isinstance(error, ValueError):
        return "unclassified_value", None
    return "unclassified_exception", None


def note_failure(custody, stage, error, run, *, event=None, proof=None, clock=now_utc):
    """Best effort local diagnostic; NEVER prevent the existing fail-closed path."""
    try:
        custody.record_failure(stage, error, run, event=event, proof=proof, clock=clock)
    except Exception:
        # Even the fixed fallback message must not interrupt revocation.
        try:
            print("WELL-571 private first-failure diagnostic unavailable; fail closed.", file=sys.stderr)
        except Exception:
            pass


def begin(api, identity, run, group, clock=now_utc, *, custody):
    """Only actual event and fresh full native membership may create pending authority."""
    stage, event, prior = "begin_custody", None, None
    try:
        validate_app(identity)
        existing = sole_check(api, identity, group, optional=True)
        custody.existing(existing, run)
    except Exception as error:
        note_failure(custody, stage, error, run, clock=clock)
        raise
    try:
        stage = "begin_event"
        record, event, _ = witnessed_event(api, run, group, False, clock)
        if existing is not None:
            proof, _ = owned_authority(existing, identity, group)
            prior = proof
            contract.match_event(proof["authority"]["binding"], event, identity)
            require(existing["status"] == "in_progress"
                    and proof["authority"]["observation"]["sequence"] == 1,
                    "existing check is terminal or prior admission requires explicit saved custody")
            # Safe reconciliation of a lost create response; no duplicate POST.
            heartbeat(api, identity, event, proof, clock=clock, custody=custody)
            return proof, event
        stage = "begin_membership"
        binding = collect_begin(api, event, identity)
        contract.match_event(binding, event, identity)
        stage = "begin_observation"
        receipt, stamp = live_observation(api, binding, identity, False, clock)
        authority = contract.make_authority(identity, binding, receipt, 1, stamp, stamp)
        contract.validate_authority(authority, identity, event, clock())
        require(sole_check(api, identity, group, optional=True) is None,
                "authority appeared before create")
        payload = {**check_payload(authority, event), "head_sha": group, "started_at": iso(clock())}
        stage = "begin_create"
        intent = custody.intent(authority)
        require(sole_check(api, identity, group, optional=True) is None,
                "authority appeared after durable creation intent")
        contract.validate_authority(authority, identity, event, clock())
        custody.validate()
        try:
            result = api.create_check(payload)
        except (OSError, ValueError):
            # Mutation result may be ambiguous. Read actual provider once;
            # never issue another create for the same invocation.
            result = sole_check(api, identity, group)
        stage = "begin_confirm"
        exact_check_owner(result, identity, group)
        actual = verify_actual_pending(api, identity, event, clock)
        require(actual["check_id"] == result["id"] and same(actual["authority"], authority),
                "actual pending App response differs from immutable admission")
        confirmed = sole_check(api, identity, group)
        require(confirmed["id"] == actual["check_id"], "actual owned check changed before custody confirmation")
        custody.confirmed(confirmed, intent)
        return actual, event
    except Exception as error:
        note_failure(custody, stage, error, run, event=event, proof=prior, clock=clock)
        # Only revoke previously authenticated exact owned provider state.
        if existing is not None:
            failure_update(api, identity, group, existing, clock, custody=custody)
        raise


def heartbeat(api, identity, event, pinned, *, custody, completed=False, clock=now_utc):
    """Refresh the SAME owned pending check after actual new membership/reviews."""
    group = event["sha"]
    stage, last = "heartbeat_custody", None
    try:
        row = sole_check(api, identity, group)
        last = custody.known(row)
    except Exception as error:
        note_failure(custody, stage, error, event["run"], event=event, clock=clock)
        raise
    try:
        stage = "heartbeat_prior"
        old, _ = owned_authority(row, identity, group)
        require(row["status"] == "in_progress", "authority not in progress")
        contract.match_event(old["authority"]["binding"], event, identity)
        contract.recheck_pending(pinned, old)
        stage = "heartbeat_event"
        record, current_event, _ = witnessed_event(api, event["run"], group, completed, clock)
        require(same(event, current_event) and record["run_attempt"] == event["attempt"],
                "actual event changed while refreshing authority")
        binding = old["authority"]["binding"]
        stage = "heartbeat_observation"
        receipt, stamp = live_observation(api, binding, identity, completed, clock)
        stage = "heartbeat_contract"
        authority = contract.make_authority(identity, binding, receipt,
                                             old["authority"]["observation"]["sequence"] + 1,
                                             old["authority"]["admitted_at"], stamp)
        contract.validate_authority(authority, identity, event, clock())
        expected = {"check_id": row["id"], "external_id": old["external_id"], "authority": authority}
        contract.recheck_pending(old, expected)
        # Compare actual previous check again. A second operator must not
        # overwrite the same observation sequence or a different admission.
        stage = "heartbeat_recheck"
        again = sole_check(api, identity, group)
        got, _ = owned_authority(again, identity, group)
        require(same(old, got) and again["status"] == "in_progress",
                "authority observation changed before refresh")
        require(same(custody.known(again), old), "durable check changed before refresh")
        contract.validate_authority(authority, identity, event, clock())
        stage = "heartbeat_update"
        try:
            api.update_check(row["id"], check_payload(authority, event))
        except (OSError, ValueError):
            pass  # read actual state once; no duplicate observation write
        stage = "heartbeat_readback"
        actual = verify_actual_pending(api, identity, event, clock)
        require(same(actual, expected), "actual refreshed App response differs")
        return actual
    except Exception as error:
        note_failure(custody, stage, error, event["run"], event=event, proof=last, clock=clock)
        failure_update(api, identity, group, row, clock, custody=custody)
        raise


def finish(api, identity, event, pinned, clock=now_utc, *, custody):
    """No successful update until actual latest Foundation AND fresh native authority."""
    group = event["sha"]
    stage, last = "finish_custody", None
    try:
        row = sole_check(api, identity, group)
        last = custody.known(row)
    except Exception as error:
        note_failure(custody, stage, error, event["run"], event=event, clock=clock)
        raise
    if row.get("status") == "completed":
        if row.get("conclusion") == "success":
            try:
                return terminal_readback(api, identity, event["run"], group, row, clock)
            except Exception as error:
                note_failure(custody, "finish_terminal_readback", error, event["run"], event=event, proof=last, clock=clock)
                failure_update(api, identity, group, row, clock, custody=custody)
                raise
        raise ValueError("prior authority is terminal non-green; no automatic retry")
    try:
        stage = "finish_prior"
        old, previous_doc = owned_authority(row, identity, group)
        contract.match_event(old["authority"]["binding"], event, identity)
        contract.recheck_pending(pinned, old)
        require(row["status"] == "in_progress", "terminal authority cannot be replayed as a new success")
        binding = old["authority"]["binding"]
        stage = "finish_foundation"
        latest, foundation, final_receipt, coverage, artifacts = authenticate_foundation(api, binding, event, clock)
        # This live post-completion observation is STRICTLY newer than the
        # Foundation final receipt. It is a provider read under App token;
        # no replay of the worker's earlier observation.
        stage = "finish_post_observation"
        current = heartbeat(api, identity, event, pinned, completed=True, clock=clock, custody=custody)
        last = current
        stage = "finish_contract"
        actual_latest = run_record(api, event["run"], group, True)
        require(same(latest, actual_latest), "Foundation superseded after fresh post-completion observation")
        fresh_check = api.get(f"check-runs/{foundation['id']}")
        require(same(fresh_check, foundation), "actual Foundation check changed before authority completion")
        decision = contract.authorize_completion(pinned, final_receipt, actual_latest, fresh_check, coverage,
                                                 current, expected_app=identity, event=event, now=clock())
        actual = verify_actual_pending(api, identity, event, clock)
        require(same(current, actual), "pending App check changed before final success")
        # Final tight provider check before the one permitted green write.
        stage = "finish_final_observation"
        final_live, _ = live_observation(api, binding, identity, True, clock)
        final_observation = current["authority"]["observation"]
        require(final_live["current_base"] == final_observation["current_base"]
                and same(final_live["landed_prefix"], final_observation["landed_prefix"])
                and same(contract.active_members(binding, final_live["landed_prefix"]),
                         final_observation["active_entries"]),
                "native target/membership changed after final authority observation")
        contract.validate_authority(current["authority"], identity, event, clock())
        external.latest_group_run(api, actual_latest)
        require(same(api.get(f"check-runs/{foundation['id']}"), foundation),
                "actual Foundation result drifted at final authority write")
        actual = verify_actual_pending(api, identity, event, clock)
        require(same(actual, current), "exact authority check changed at final green write")
        require(same(custody.known(sole_check(api, identity, group)), current),
                "durable exact authority observation changed before green write")
        contract.validate_authority(current["authority"], identity, event, clock())
        stamp = iso(clock())
        document = {"schema": FINAL_SCHEMA, "authority": current["authority"],
                    "completion": decision, "foundation": {"run": latest["id"],
                    "attempt": latest["run_attempt"], "check_id": foundation["id"],
                    "coverage": coverage, "artifacts": artifacts}, "completed_at": stamp}
        payload = {"name": AUTHORITY, "status": "completed", "conclusion": "success",
                   "external_id": current["external_id"], "completed_at": stamp,
                   "output": output_for(document)}
        stage = "finish_green"
        try:
            api.update_check(current["check_id"], payload)
        except (OSError, ValueError):
            pass  # reconcile exact final provider state; never repeat success
        stage = "finish_readback"
        after = sole_check(api, identity, group)
        proof, emitted = owned_authority(after, identity, group)
        require(after["status"] == "completed" and after["conclusion"] == "success"
                and proof["check_id"] == current["check_id"] and same(emitted, document),
                "final App authority update not verified by actual provider")
        return {"status": "actual_authority_completed", "check_id": after["id"],
                "group": group, "foundation_check_id": foundation["id"],
                "binding_sha256": policy.digest(binding)}
    except Exception as error:
        note_failure(custody, stage, error, event["run"], event=event, proof=last, clock=clock)
        failure_update(api, identity, group, row, clock, custody=custody)
        raise


def canonical_state_root():
    """Resolve real account home, not caller-set HOME/XDG/CLI aliases."""
    return Path(pwd.getpwuid(os.getuid()).pw_dir) / ".newyou-queue-authority-v1"


class Custody:
    """One App/group journal under the canonical locked private directory.

    A durable create-intent is committed *before* any POST. Unknown creation
    survives process restart; exact late readback is recorded but remains held
    for independent operator reconciliation, never another POST or success.
    """
    def __init__(self, root, directory, lock, identity, group, lock_name):
        self.root, self.directory, self.lock = root, directory, lock
        self.identity, self.group, self.lock_name = identity, group, lock_name
        self.name = f"authority-{identity['id']}-{group}.json"
        self.active = True

    def validate(self):
        require(self.active and os.path.samestat(os.fstat(self.directory), self.root.lstat())
                and os.path.samestat(os.fstat(self.lock),
                    os.stat(self.lock_name, dir_fd=self.directory, follow_symlinks=False)),
                "canonical authority custody inode changed or released")

    def read(self):
        self.validate()
        try:
            fd = os.open(self.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC, dir_fd=self.directory)
        except FileNotFoundError:
            return None
        with os.fdopen(fd, "rb") as stream:
            meta = os.fstat(stream.fileno())
            require(stat.S_ISREG(meta.st_mode) and meta.st_uid == os.getuid()
                    and not meta.st_mode & 0o077 and meta.st_nlink == 1
                    and 0 < meta.st_size <= 16384, "unsafe private creation custody journal")
            raw = stream.read(16385)
        require(len(raw) == meta.st_size, "private creation journal changed")
        record = q.strict_json(raw.decode())
        require(isinstance(record, dict) and set(record) == {
            "schema", "app", "group", "state", "run", "attempt", "binding_sha256",
            "initial_authority_sha256", "admitted_at", "external_id", "check_id"}
            and record["schema"] == CUSTODY_SCHEMA and same(record["app"], self.identity)
            and record["group"] == self.group and bounded_id(record["run"]) and bounded_id(record["attempt"])
            and re.fullmatch(r"[0-9a-f]{64}", record["binding_sha256"])
            and re.fullmatch(r"[0-9a-f]{64}", record["initial_authority_sha256"])
            and policy.timestamp(record["admitted_at"]) == record["admitted_at"]
            and record["external_id"] == EXTERNAL_PREFIX + record["binding_sha256"]
            and ((record["state"] == "create_intent" and record["check_id"] is None)
                 or (record["state"] in ("known", "late_readback_held") and bounded_id(record["check_id"]))),
            "malformed or mismatched private creation custody")
        return record

    def store(self, value, previous):
        self.validate()
        require(same(self.read(), previous), "private authority custody changed")
        suffix = secrets.token_hex(16)
        temp = "." + self.name + "." + suffix
        fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC,
                     0o600, dir_fd=self.directory)
        try:
            with os.fdopen(fd, "wb") as stream:
                stream.write(compact(value).encode())
                stream.flush()
                os.fsync(stream.fileno())
            self.validate()
            require(same(self.read(), previous), "private journal changed before publication")
            if previous is None:
                # No overwrite of unexpected existing initial custody.
                os.link(temp, self.name, src_dir_fd=self.directory, dst_dir_fd=self.directory,
                        follow_symlinks=False)
                os.unlink(temp, dir_fd=self.directory)
            else:
                os.replace(temp, self.name, src_dir_fd=self.directory, dst_dir_fd=self.directory)
            os.fsync(self.directory)
            require(same(self.read(), value), "durable creation journal readback differs")
        finally:
            try:
                os.unlink(temp, dir_fd=self.directory)
            except FileNotFoundError:
                pass

    def record_failure(self, stage, error, run, *, event=None, proof=None, clock=now_utc):
        self.validate()
        require(stage in DIAGNOSTIC_STAGES and bounded_id(run), "invalid diagnostic selector")
        known = self.read()
        attempt = known["attempt"] if known is not None else None
        check_id = known["check_id"] if known is not None and known["state"] == "known" else None
        binding_sha = known["binding_sha256"] if known is not None else None
        if known is not None:
            require(known["run"] == run, "diagnostic run differs from custody")
        elif event is not None:
            contract.validate_event(event)
            require(event["sha"] == self.group and event["run"] == run, "diagnostic event differs")
            attempt = event["attempt"]
        sequence, observed = None, None
        if proof is not None and known is not None and known["state"] == "known":
            # An invalid optional snapshot must not erase the first-failure
            # category or be reported as a verified observation.
            try:
                contract.proof_shape(proof)
                authority = proof["authority"]
                binding = authority["binding"]
                require(same(authority["app"], self.identity)
                        and binding["sha"] == self.group and binding["run"] == run
                        and binding["attempt"] == attempt and proof["check_id"] == check_id
                        and policy.digest(binding) == binding_sha
                        and authority["admitted_at"] == known["admitted_at"],
                        "diagnostic last observation differs from known custody")
                sequence = authority["observation"]["sequence"]
                observed = authority["observation"]["observed_at"]
            except (ValueError, KeyError, TypeError, AttributeError):
                sequence, observed = None, None
        category, guard = diagnostic_category(error)
        record = {"schema": FAILURE_DIAGNOSTIC_SCHEMA, "app_id": self.identity["id"],
                  "group": self.group, "run": run, "attempt": attempt, "check_id": check_id,
                  "binding_sha256": binding_sha, "last_verified_sequence": sequence, "last_verified_observed_at": observed,
                  "stage": stage, "category": category, "known_guard_sha256": guard,
                  "recorded_at": iso(clock())}
        name = self.name + ".first-failure.json"
        # Exclusive atomic first publication under the existing held lock.
        # A prior record (including crash/restart) is never replaced.
        temp = "." + name + "." + secrets.token_hex(16)
        fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC,
                     0o600, dir_fd=self.directory)
        try:
            with os.fdopen(fd, "wb") as stream:
                stream.write(compact(record).encode())
                stream.flush()
                os.fsync(stream.fileno())
            self.validate()
            try:
                os.link(temp, name, src_dir_fd=self.directory, dst_dir_fd=self.directory,
                        follow_symlinks=False)
            except FileExistsError:
                return False
            os.unlink(temp, dir_fd=self.directory)
            os.fsync(self.directory)
            self.validate()
            fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC, dir_fd=self.directory)
            with os.fdopen(fd, "rb") as stream:
                meta = os.fstat(stream.fileno())
                expected = compact(record).encode()
                require(stat.S_ISREG(meta.st_mode) and meta.st_uid == os.getuid()
                        and not meta.st_mode & 0o077 and meta.st_nlink == 1
                        and meta.st_size == len(expected) and stream.read(len(expected)+1) == expected,
                        "private first-failure diagnostic readback differs")
            return True
        finally:
            try:
                os.unlink(temp, dir_fd=self.directory)
            except FileNotFoundError:
                pass

    def intent(self, authority):
        binding = authority["binding"]
        record = {"schema": CUSTODY_SCHEMA, "app": self.identity, "group": self.group,
                  "state": "create_intent", "run": binding["run"], "attempt": binding["attempt"],
                  "binding_sha256": policy.digest(binding), "initial_authority_sha256": policy.digest(authority),
                  "admitted_at": authority["admitted_at"], "external_id": contract.external_id(binding),
                  "check_id": None}
        self.store(record, None)
        return record

    def matches(self, row, record, *, initial=False):
        proof, _ = owned_authority(row, self.identity, self.group)
        witness = proof["authority"]
        binding = witness["binding"]
        require(binding["run"] == record["run"] and binding["attempt"] == record["attempt"]
                and policy.digest(binding) == record["binding_sha256"]
                and witness["admitted_at"] == record["admitted_at"]
                and proof["external_id"] == record["external_id"]
                and (record["check_id"] is None or proof["check_id"] == record["check_id"])
                and (not initial or (row["status"] == "in_progress"
                    and policy.digest(witness) == record["initial_authority_sha256"])),
                "actual authority check differs from durable original creation intent")
        return proof

    def confirmed(self, row, record):
        self.matches(row, record, initial=True)
        value = {**record, "state": "known", "check_id": row["id"]}
        self.store(value, record)

    def existing(self, row, run):
        record = self.read()
        if record is None:
            require(row is None, "unmanaged actual authority check; no automatic adoption")
            return
        require(record["run"] == run, "actual group was reserved for a different run")
        if record["state"] == "create_intent":
            if row is not None:
                self.matches(row, record, initial=True)
                self.store({**record, "state": "late_readback_held", "check_id": row["id"]}, record)
            raise ValueError("prior creation uncertain; exact private reconciliation required, no retry")
        require(record["state"] == "known" and row is not None,
                "prior held or missing authority cannot be recreated")
        self.matches(row, record)

    def known(self, row):
        record = self.read()
        require(record is not None and record["state"] == "known",
                "authority mutation lacks confirmed private creation custody")
        return self.matches(row, record)


@contextmanager
def single_writer(root, app, group):
    """Fixed owner-local single writer; not a distributed lock."""
    validate_app(app)
    require(q.valid_sha(group), "invalid single-writer group")
    canonical = canonical_state_root()
    require(Path(root) == canonical and canonical.is_absolute(),
            "alternate private authority state root forbidden")
    parent = os.open(canonical.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        meta = os.fstat(parent)
        require(stat.S_ISDIR(meta.st_mode) and meta.st_uid == os.getuid() and not meta.st_mode & 0o022,
                "unsafe canonical account state parent")
        try:
            os.mkdir(canonical.name, mode=0o700, dir_fd=parent)
        except FileExistsError:
            pass
        os.fsync(parent)
        directory = os.open(canonical.name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC,
                            dir_fd=parent)
        try:
            meta = os.fstat(directory)
            require(meta.st_uid == os.getuid() and not meta.st_mode & 0o077
                    and os.path.samestat(meta, canonical.lstat()), "unsafe owner-only canonical authority root")
            name = f"authority-{app['id']}-{group}.lock"
            fd = os.open(name, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_CLOEXEC,
                         0o600, dir_fd=directory)
            try:
                meta = os.fstat(fd)
                require(stat.S_ISREG(meta.st_mode) and meta.st_uid == os.getuid()
                        and not meta.st_mode & 0o077 and meta.st_nlink == 1,
                        "unsafe private broker lock")
                try:
                    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError as exc:
                    raise ValueError("another private broker operator owns this group") from exc
                os.fsync(directory)
                custody = Custody(canonical, directory, fd, app, group, name)
                custody.validate()
                try:
                    yield custody
                finally:
                    custody.active = False
            finally:
                os.close(fd)
        finally:
            os.close(directory)
    finally:
        os.close(parent)

def terminal_readback(api, identity, run, group, row, clock=now_utc):
    """Read exact already-completed prior authority, never create or green again."""
    proof, document = owned_authority(row, identity, group)
    binding = proof["authority"]["binding"]
    require(row.get("status") == "completed" and row.get("conclusion") == "success",
            "authority is already terminal non-green")
    record = api.run(run)
    require(binding["run"] == run and q.exact_group_run(record, group)
            and record["run_attempt"] == binding["attempt"]
            and record["status"] == "completed" and record["conclusion"] == "success",
            "terminal authority is superseded or current Foundation differs")
    external.latest_group_run(api, record)
    foundation = api.get(f"check-runs/{document['foundation']['check_id']}")
    require(foundation["name"] == FOUNDATION and foundation["head_sha"] == group
            and foundation["app"]["id"] == ACTIONS_APP
            and foundation["check_suite"]["id"] == record["check_suite_id"]
            and foundation["status"] == "completed" and foundation["conclusion"] == "success",
            "prior terminal authority no longer binds current exact Foundation")
    queue = api.queue()
    require(queue.get("id") == binding["queue_id"],"prior terminal authority native queue changed")
    active=q.membership_entries(queue,allow_empty=True)
    verify_public(binding["policy"],api.rules(queue["id"],identity["id"]),identity["id"])
    members = binding["entries"]
    if any(v.get("id") in {m["entry_id"] for m in members}
           or v.get("pullRequest", {}).get("number") in {m["pr"] for m in members}
           for v in active):
        # Still queued: verify actual current native authority instead of
        # blindly retaining a green old check after a policy/review change.
        live_observation(api, binding, identity, True, clock)
    # If no member remains queued, this is only immutable prior check
    # readback. Actual landed/ref outcome belongs to the external result gate.
    return {"status": "already_completed_readback_only", "check_id": proof["check_id"],
            "group": group, "foundation_check_id": foundation["id"],
            "binding_sha256": policy.digest(binding)}


def watch(api, identity, run, group, clock=now_utc, sleep=time.sleep, monotonic=time.monotonic, *, custody):
    """Explicit bounded one-group operator; never automatically enqueue/retry."""
    started = monotonic()
    try:
        existing = sole_check(api, identity, group, optional=True)
        custody.existing(existing, run)
    except Exception as error:
        note_failure(custody, "watch_custody", error, run, clock=clock)
        raise
    if existing is not None and existing.get("status") == "completed":
        if existing.get("conclusion") == "success":
            try:
                return terminal_readback(api, identity, run, group, existing, clock)
            except Exception as error:
                note_failure(custody, "watch_terminal_readback", error, run, clock=clock)
                failure_update(api, identity, group, existing, clock, custody=custody)
                raise
        raise ValueError("prior exact authority is terminal non-green; no automatic retry")
    pinned, event = begin(api, identity, run, group, clock, custody=custody)
    last = pinned
    while monotonic() - started < MAX_WAIT_SECONDS:
        try:
            stage = "watch_run"
            record = api.run(run)
            require(q.exact_group_run(record, group) and record["run_attempt"] == event["attempt"],
                    "actual native run/attempt superseded")
            if record["status"] == "completed":
                stage = "watch_latest"
                external.latest_group_run(api, record)
                require(record["conclusion"] == "success", "actual Foundation did not succeed")
                stage = "watch_finish"
                return finish(api, identity, event, pinned, clock, custody=custody)
            require(record["status"] in q.ACTIVE_RUN_STATES and record["conclusion"] is None,
                    "actual native run is no longer eligible")
            stage = "watch_latest"
            external.latest_group_run(api, record, active=True)
            stage = "watch_heartbeat"
            refreshed = heartbeat(api, identity, event, pinned, clock=clock, custody=custody)
            last = refreshed
            observed = when(refreshed["authority"]["observation"]["observed_at"])
            # Avoid sleeping beyond the bounded heartbeat window after long
            # provider reads; the hosted verifier independently rejects stale.
            stage = "watch_sleep"
            sleep(max(0, HEARTBEAT_SECONDS - (clock() - observed).total_seconds()))
        except Exception as error:
            note_failure(custody, stage, error, run, event=event, proof=last, clock=clock)
            row = sole_check(api, identity, group)
            failure_update(api, identity, group, row, clock, custody=custody)
            raise
    error = ValueError("authority operator time limit reached; group remains non-green")
    note_failure(custody, "watch_timeout", error, run, event=event, proof=last, clock=clock)
    row = sole_check(api, identity, group)
    failure_update(api, identity, group, row, clock, custody=custody)
    raise error


def main(argv=None, provider=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app-id", type=int, required=True)
    parser.add_argument("--installation-id", type=int, required=True)
    parser.add_argument("--app-slug", required=True)
    parser.add_argument("--run", type=int, required=True)
    parser.add_argument("--group", required=True)
    parser.add_argument("--key-file", required=True, type=Path)
    parser.add_argument("--installation-selection-proof", required=True, type=Path,
                        help="private independently authenticated founder settings receipt")
    parser.add_argument("--private-state", type=Path, default=canonical_state_root(),
                        help="only the fixed canonical owner-private root is accepted")
    args = parser.parse_args(argv)
    try:
        identity = app_identity(args.app_id, args.installation_id, args.app_slug)
        require(bounded_id(args.run) and q.valid_sha(args.group), "invalid exact native group selector")
        require(not os.environ.get("GITHUB_ACTIONS") and not os.environ.get("RUNNER_ENVIRONMENT"),
                "private broker is never a hosted workflow credential transport")
        with single_writer(args.private_state, identity, args.group) as custody:
            try:
                api = provider or enroll(identity, args.key_file, selection=read_private_selection(args.installation_selection_proof))
                require(same(api.identity, identity), "actual provider owned App identity differs")
            except Exception as error:
                note_failure(custody, "enrollment", error, args.run)
                raise
            result = watch(api, identity, args.run, args.group, custody=custody)
        print(compact(result))
        return 0
    except Exception:
        # Never emit raw exceptions, provider responses, requests, private key
        # paths, JWTs, installation tokens or untrusted check output.
        print("WELL-571 private authority HOLD: exact group proof unavailable or non-green; reconcile provider state.", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
