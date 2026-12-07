"""The wanderfill marker in a bio: the owner's text is never changed around it."""

from __future__ import annotations

import pytest

from wanderfill import bio
from wanderfill.bio import BioError, Block

OWNER = "<p>I&rsquo;m not a fan.</p>\n<p>&nbsp;</p>"


def test_a_marker_alone_is_one_comment_at_the_end_and_comes_back_out_exactly():
    new = bio.render(OWNER, Block(None, {"cli@m5x": "2026-12-07T12:00Z"}))
    assert new == OWNER + '\n<!-- wanderfill {"cli@m5x":"2026-12-07T12:00Z"} -->'
    assert bio.parse(new) == (Block(None, {"cli@m5x": "2026-12-07T12:00Z"}), False)
    assert bio.render(new, None) == OWNER
    assert bio.public_text(new) == bio.public_text(OWNER)


def test_the_public_line_is_found_by_its_text_with_no_closing_comment():
    new = bio.render(OWNER, Block("🌍", {"a": "1"}))
    assert new.endswith('<!-- wanderfill {"_line":"🌍","a":"1"} -->\n<p>🌍</p>')
    assert bio.parse(new) == (Block("🌍", {"a": "1"}), False)
    assert bio.render(new, Block(None, {"a": "2"})) == OWNER + '\n<!-- wanderfill {"a":"2"} -->'
    assert bio.render(new, None) == OWNER


def test_text_the_owner_wrote_after_the_marker_is_kept():
    new = bio.render(OWNER, Block("W", {"a": "1"})) + "\n<p>added later on the site</p>"
    again = bio.render(new, Block("W", {"a": "2"}))
    assert again == OWNER + "\n<p>added later on the site</p>" + (
        '\n<!-- wanderfill {"_line":"W","a":"2"} -->\n<p>W</p>')


def test_a_line_the_owner_deleted_on_the_site_is_gone_not_an_error():
    with_line = bio.render(OWNER, Block("W", {"a": "1"}))
    deleted = with_line.replace("\n<p>W</p>", "")
    assert bio.parse(deleted) == (Block(None, {"a": "1"}), False)
    assert bio.render(deleted, None) == OWNER


def test_the_marker_cannot_close_its_comment():
    new = bio.render(OWNER, Block(None, {"k": "a-->b--c<!--", "d": "2026-12-07"}))
    marker = new.split("<!-- wanderfill ", 1)[1].rsplit(" -->", 1)[0]
    assert "--" not in marker and "<" not in marker and ">" not in marker
    assert "2026-12-07" in marker  # single dashes stay readable
    assert bio.parse(new)[0].data == {"k": "a-->b--c<!--", "d": "2026-12-07"}


def test_the_line_is_text_not_html():
    new = bio.render(OWNER, Block("<script>x</script> & co", {}))
    assert "<script>" not in new
    assert bio.parse(new)[0].line == "<script>x</script> & co"
    with pytest.raises(BioError):
        bio.render(OWNER, Block("two\nlines", {}))
    with pytest.raises(BioError):
        bio.render(OWNER, Block(None, {"_line": "sneaked in"}))


def test_the_hand_written_line_of_2026_12_07_is_replaced_and_nothing_else():
    old = OWNER + bio.LEGACY
    assert bio.parse(old) == (None, True)
    assert bio.render(old, Block(None, {"a": "1"})) == OWNER + '\n<!-- wanderfill {"a":"1"} -->'
    mention = OWNER + "<p>I use wanderfill</p>"
    assert bio.render(mention, None) == mention


@pytest.mark.parametrize("broken", [
    bio.render(OWNER, Block(None, {"a": "1"})) * 2,
    OWNER + "\n<!-- wanderfill {not json} -->",
    OWNER + '\n<!-- wanderfill {"a": 1} -->',
    OWNER + "\n<!-- wanderfill {cut off",
])
def test_a_marker_doubled_or_edited_by_hand_is_refused_not_repaired(broken):
    with pytest.raises(BioError):
        bio.render(broken, Block(None, {"x": "1"}))


def test_png_size_refuses_what_is_not_a_png():
    with pytest.raises(BioError):
        bio.png_size(b"GIF89a" + b"\x00" * 30)
