"""``wanderfill bio``: the wanderfill marker in the profile's bio.

``bio show`` reads only. ``bio set`` changes the marker and nothing else of the bio: one
HTML comment of key/value pairs for sync between devices, which the public page does not
show, and optionally one public line after it.
It previews by default and sends only with ``--confirm --expect HASH``, where HASH is the
one the preview printed for the bio as it was then. So what is sent is a change to the bio
the owner was shown, never to one somebody edited on the site in between.

What a save sends and why is in ``NomadMania.save_bio``: the bio and the avatar re-sent,
never a link. It is one request, never retried, and the settings are read back and
compared field by field. Writing to the profile's settings is its own kind of write
(AGENTS.md rule 5): ask the owner before the first one.
"""

from __future__ import annotations

import hashlib
import json
import sys

from .. import bio as biomod
from . import common


def _hash(text: str) -> str:
    return hashlib.sha256((text or "").encode("utf-8")).hexdigest()[:12]


def _describe(block: biomod.Block | None) -> list[str]:
    if block is None:
        return ["  (no wanderfill marker)"]
    line = "(none)" if block.line is None else block.line
    data = json.dumps(block.data, ensure_ascii=False, sort_keys=True) if block.data else "{}"
    return [f"  public line:    {line}", f"  private marker: {data}"]


def _tail(text: str, n: int = 160) -> str:
    return ("…" if len(text) > n else "") + text[-n:]


def cmd_bio_show(args) -> int:
    c = common._client(args)
    s = c.settings()
    bio = s.get("bio") or ""
    block, legacy = biomod.parse(bio)
    print(f"bio: {len(bio)} characters, hash {_hash(bio)}")
    print("\n".join(_describe(block)))
    if legacy:
        print("  also the hand-written line of 2026-12-07; the next `bio set` replaces it")
    if args.public:
        pub = (c.profile(int(s["user_id"])).get("user_data") or {}).get("bio") or ""
        print(f"public bio (profile/get-profile-data), end: {_tail(pub)!r}")
        print(f"  private marker visible there: {'wanderfill {' in pub}")
    return 0


def _pairs(items: list[str]) -> dict[str, str]:
    out = {}
    for item in items or []:
        key, sep, value = item.partition("=")
        if not sep or not key:
            raise biomod.BioError(f"--set takes KEY=VALUE, not {item!r}")
        out[key] = value
    return out


def cmd_bio_set(args) -> int:
    c = common._client(args)
    before = c.settings()
    bio = before.get("bio") or ""
    block, legacy = biomod.parse(bio)

    if args.remove:
        new_block = None
    else:
        new_block = biomod.Block(
            line=block.line if block else None,
            data=dict(block.data) if block else {},
        )
        if args.line is not None:
            new_block.line = args.line
        if args.no_line:
            new_block.line = None
        new_block.data.update(_pairs(args.set))
        for key in args.unset or []:
            new_block.data.pop(key, None)
    new_bio = biomod.render(bio, new_block)
    if new_bio == bio:
        print("nothing to change: the bio already says this")
        return 0

    print(f"account {before.get('user_id')}; bio {len(bio)} → {len(new_bio)} characters")
    print("now:")
    print("\n".join(_describe(block)))
    if legacy:
        print("  and the hand-written line of 2026-12-07, which goes")
    print("after:")
    print("\n".join(_describe(new_block)))
    print(f"bio source, end:    {_tail(new_bio)!r}")
    print(f"public text, end:   {_tail(biomod.public_text(new_bio))!r}")
    avatar = before.get("avatar")
    print("sends: update2, bio"
          + (", and the avatar re-sent from /img/avatars/original (the server deletes it "
             "otherwise)" if avatar else "; no avatar is set, so none is sent")
          + ". No link, name, birth date, home region or privacy field.")

    current = _hash(bio)
    if not args.confirm:
        print(f"\ndry run; nothing sent. To send this: add --confirm --expect {current}")
        return 0
    if args.expect != current:
        print(f"refused: the bio is now {current}, and --expect says {args.expect}. "
              "Run it again without --confirm and read the preview.", file=sys.stderr)
        return 2
    png = c.avatar_original(int(before["user_id"])) if avatar else None
    if png is not None:
        print(f"avatar original: {len(png) / 1024 / 1024:.1f} MB, sent along", file=sys.stderr)
    after = c.save_bio(new_bio, before=before, avatar_png=png)
    print(f"saved and read back: the bio is as sent ({_hash(after['bio'])}), "
          "no other field changed")
    return 0


def add_profile(sub) -> None:
    """The subcommand bio, in the place build_parser gives it."""
    b = sub.add_parser(
        "bio",
        help="a private sync marker at the end of your bio, and an optional public line",
        description=(
            "One HTML comment at the end of the bio, holding key/value pairs: the public "
            "profile does not show it, and `user/get-settings` returns it to this account's "
            "token. --line adds one public line after it (plain text; emoji show, links do "
            "not). The rest of the bio is never changed."
        ),
    )
    bsub = b.add_subparsers(dest="bio_command", required=True)

    show = bsub.add_parser("show", help="read the marker (read-only)")
    show.add_argument("--public", action="store_true",
                      help="also read what the public profile shows")
    show.set_defaults(func=cmd_bio_show)

    st = bsub.add_parser("set", help="change the marker — dry run unless --confirm --expect")
    st.add_argument("--line",
                    help="a public line after the marker (plain text; emoji show, links do not)")
    st.add_argument("--no-line", action="store_true", help="drop the public line, keep the marker")
    st.add_argument("--set", action="append", metavar="KEY=VALUE",
                    help="put a key in the private marker; repeatable")
    st.add_argument("--unset", action="append", metavar="KEY",
                    help="take a key out of the private marker; repeatable")
    st.add_argument("--remove", action="store_true",
                    help="take the marker and its line out of the bio")
    st.add_argument("--confirm", action="store_true", help="actually send it")
    st.add_argument("--expect", help="the bio hash the preview printed")
    st.set_defaults(func=cmd_bio_set)
