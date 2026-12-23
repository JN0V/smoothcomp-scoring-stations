"""build.py takes a profile's edition in any case, and still takes it in lower case."""
import pytest

KEYS = {
    'home': 'YTMG3-N6DKC-DKB77-7M9GH-8HVX7',
    'pro': 'VK7JG-NPHTM-C97JM-9MPGT-3V66T',
}


def product_key(built):
    keys = built.document().getElementsByTagName('Key')
    assert len(keys) == 1
    node = keys[0].firstChild
    return node.data.strip() if node is not None else ''


@pytest.mark.parametrize('written, edition', [
    ('pro', 'pro'), ('Pro', 'pro'), ('PRO', 'pro'), ('Home', 'home'), ('home', 'home'),
])
def test_profile_edition_in_any_case_builds_it(build, profile, written, edition):
    profile.set(edition=written)

    built = build()

    assert built.returncode == 0, built.stderr
    assert product_key(built) == KEYS[edition]


def test_auto_in_capitals_leaves_the_key_blank(build, profile):
    profile.set(edition='Auto')

    built = build()

    assert built.returncode == 0, built.stderr
    assert product_key(built) == ''


def test_edition_option_overrides_an_unknown_profile_edition(build, profile):
    profile.set(edition='enterprise')

    built = build('--edition', 'pro')

    assert built.returncode == 0, built.stderr
    assert product_key(built) == KEYS['pro']
