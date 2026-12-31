"""Private explicit App selected-repository qualification, no operational check.

Produces a sanitized v2 metadata-inventory selection receipt for subsequent
independent founder review. The inventory token has metadata:read only, no
caller repository filter, and is revoked before receipt publication. A
receipt alone is not authority to use the operational App or enqueue.
"""
import argparse
import os
from pathlib import Path
import stat
import sys

from tools import merge_group_broker as b


def retain(record,path):
    parent=Path(path).parent
    directory=os.open(parent,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW|os.O_CLOEXEC)
    try:
        meta=os.fstat(directory)
        b.require(meta.st_uid==os.getuid() and not meta.st_mode&0o077,
                  "selection receipt parent must be owner-private")
        fd=os.open(Path(path).name,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW|os.O_CLOEXEC,
                   0o600,dir_fd=directory)
        with os.fdopen(fd,"wb") as stream:
            stream.write(b.compact(record).encode())
            stream.flush()
            os.fsync(stream.fileno())
        os.fsync(directory)
    finally:
        os.close(directory)


def main(argv=None,collector=b.qualify_metadata_selection):
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app-id",required=True,type=int)
    parser.add_argument("--installation-id",required=True,type=int)
    parser.add_argument("--app-slug",required=True)
    parser.add_argument("--key-file",required=True,type=Path)
    parser.add_argument("--output",required=True,type=Path)
    args=parser.parse_args(argv)
    try:
        app=b.app_identity(args.app_id,args.installation_id,args.app_slug)
        b.require(not os.environ.get("GITHUB_ACTIONS") and not os.environ.get("RUNNER_ENVIRONMENT"),
                  "private selection receipt operator forbidden in hosted workers")
        record=collector(app,args.key_file)
        # The actual output is only sanitized inventory metadata; no key,
        # JWT or token is stored. Check exact receipt before publication.
        expected=b.metadata_selection_record(record["metadata_inventory"],app)
        b.require(b.same(record,expected),"actual selection envelope differs")
        retain(record,args.output)
        print(b.compact({"schema":record["schema"],"receipt_sha256":b.policy.digest(record),
                         "status":"selection_verified_founder_certificate_still_required"}))
        return 0
    except Exception:
        print("WELL-571 actual App metadata selection HOLD; no qualified receipt emitted.",file=sys.stderr)
        return 1


if __name__=="__main__":
    raise SystemExit(main())
