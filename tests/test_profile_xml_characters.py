"""build.py with profile values that XML writes in another form (&, <).

The answer file is parsed as Windows Setup would read it: each local
account is found by its group, and its name and display name are read
as text, the XML form undone.
"""


def local_account(built, group):
    """The <LocalAccount> of the answer file whose <Group> is the one given."""
    for account in built.document().getElementsByTagName('LocalAccount'):
        if text_of(account, 'Group') == group:
            return account
    raise AssertionError(f'no local account in the group {group}')


def text_of(element, tag):
    """Text of the one child element named tag, as a reader of the XML sees it."""
    (child,) = element.getElementsByTagName(tag)
    return ''.join(node.data for node in child.childNodes if node.nodeType == node.TEXT_NODE)


def test_an_ampersand_in_the_organization_reaches_the_display_name(build, profile):
    # Ampersand in the name.
    # Given a profile whose organization is "Kung Fu & Wushu Federation",
    # When build.py runs on it,
    # Then the answer file is written and the station account's display
    # name reads "Kung Fu & Wushu Federation".
    # Clauses:
    # - the organization holds "&": profile.set(organization=...)
    # - build succeeds: returncode 0, stderr shown (the traceback today)
    # - the file is written: built.written
    # - the station account (group Users), not the admin: local_account(..., 'Users')
    # - its display name is the value exactly, "&" not "&amp;": equality on the parsed text
    # Cheapest wrong change: dropping the "&" or writing "&amp;amp;" -> the equality fails.
    profile.set(organization='Kung Fu & Wushu Federation')

    built = build()

    assert built.returncode == 0, built.stderr
    assert built.written
    station = local_account(built, 'Users')
    assert text_of(station, 'DisplayName') == 'Kung Fu & Wushu Federation'


def test_a_less_than_sign_in_the_organization_reaches_the_display_name(build, profile):
    # Less-than sign in the name.
    # Given a profile whose organization is "Judo <Lyon>",
    # When build.py runs on it,
    # Then the answer file is written and the station account's display
    # name reads "Judo <Lyon>".
    # Clauses:
    # - the organization holds "<" and ">": profile.set(organization=...)
    # - build succeeds and the file is written: returncode 0, built.written
    # - the station account's display name, exactly: equality on the parsed text
    # Cheapest wrong change: escaping only "&" -> build still fails on "<";
    # stripping the brackets -> the equality fails.
    profile.set(organization='Judo <Lyon>')

    built = build()

    assert built.returncode == 0, built.stderr
    assert built.written
    station = local_account(built, 'Users')
    assert text_of(station, 'DisplayName') == 'Judo <Lyon>'


def test_an_ampersand_in_the_admin_account_reaches_its_name(build, profile):
    # Account name.
    # Given a profile whose administrator account is "R&D",
    # When build.py runs on it,
    # Then the answer file is written and the account's name in it reads "R&D".
    # Clauses:
    # - the admin account holds "&": profile.set(admin_account='R&D')
    # - build succeeds and the file is written: returncode 0, built.written
    # - the administrator account (group Administrators): local_account(..., 'Administrators')
    # - its <Name> is "R&D" exactly: equality on the parsed text
    # Cheapest wrong change: escaping the organization only -> build fails here.
    profile.set(admin_account='R&D')

    built = build()

    assert built.returncode == 0, built.stderr
    assert built.written
    admin = local_account(built, 'Administrators')
    assert text_of(admin, 'Name') == 'R&D'


def test_the_example_organization_reads_as_written(build):
    # Plain name, kept as today.
    # Given the example profile unchanged,
    # When build.py runs on it,
    # Then the station account's display name reads "Example Federation".
    # Clauses:
    # - the example profile unchanged: no profile.set
    # - the station account's display name, exactly: equality on the parsed text
    # Cheapest wrong change: escaping twice or quoting the value -> the equality fails.
    built = build()

    assert built.returncode == 0, built.stderr
    station = local_account(built, 'Users')
    assert text_of(station, 'DisplayName') == 'Example Federation'
