"""build.py on the language a profile names: the answer file for a language the
stations have messages for (a top-level key of windows/strings.json), or one line
naming the languages accepted, with nothing written."""
import json

SECRETS = ('config', 'smoothcomp-scoring-stations', 'profile.secrets.env')


def the_one_line(built):
    """The error build.py printed, checked to be one line and no traceback."""
    assert 'Traceback' not in built.stderr, built.stderr
    lines = [line for line in built.stderr.splitlines() if line.strip()]
    assert len(lines) == 1, (built.returncode, built.stdout, built.stderr)
    return lines[0]


def stops_on_the_language(build, profile, tmp_path, language):
    profile.set(language=language)

    built = build()

    line = the_one_line(built)
    assert line == f'{profile.folder}/profile.json: language "{language}" is not one of: en, fr', line
    assert built.returncode != 0
    assert not built.written
    assert not tmp_path.joinpath(*SECRETS).exists()
    assert not (tmp_path / 'config').exists() or not any((tmp_path / 'config').rglob('*.secrets.env'))


def test_unknown_language_stops_on_one_line(build, profile, tmp_path):
    # Unknown language.
    # Given a profile.json with "language": "fr-FR"
    # When I run build.py
    # Then it stops on one line naming profile.json, fr-FR and the languages en, fr,
    #   and writes neither an answer file nor a secrets file.
    # Clauses:
    #   - the profile says "fr-FR": profile.set(language='fr-FR'), the rest as the example
    #   - one line, no traceback: the_one_line
    #   - naming profile.json (its path), "fr-FR" and en, fr: the line is exactly
    #     '<profile>/profile.json: language "fr-FR" is not one of: en, fr'
    #   - it stops: returncode != 0
    #   - no answer file: nothing at the --output path
    #   - no secrets file: no *.secrets.env under the test's XDG_CONFIG_HOME
    # Cheapest wrong change: checking the language after read_secrets, which prints
    # the line but leaves a secrets file, failing the secrets check; or a message
    # without the languages, failing the line.
    stops_on_the_language(build, profile, tmp_path, 'fr-FR')


def test_another_language_stops_the_same_way(build, profile, tmp_path):
    # Another language.
    # Given "language": "de"
    # When I run build.py
    # Then it stops the same way: one line naming profile.json, "de" and en, fr,
    #   no answer file, no secrets file.
    # Clauses: as for fr-FR, with "de" in the line.
    # Cheapest wrong change: refusing only values holding a "-" (a region form),
    # which builds "de" and fails the line count.
    stops_on_the_language(build, profile, tmp_path, 'de')


def test_language_in_capitals_stops_the_same_way(build, profile, tmp_path):
    # Other case.
    # Given "language": "FR"
    # When I run build.py
    # Then it stops the same way: one line naming profile.json, "FR" and en, fr,
    #   no answer file, no secrets file.
    # Clauses: as for fr-FR, with "FR" as written in the profile in the line.
    # Cheapest wrong change: lower-casing the value before the check, as the
    # edition does, which builds "FR" and fails the line count.
    stops_on_the_language(build, profile, tmp_path, 'FR')


def test_known_languages_build_with_that_language(build, profile):
    # Known languages.
    # Given "language": "fr", then "en"
    # When I run build.py
    # Then the answer file is written and its embedded public.json holds that language.
    # Clauses:
    #   - each of fr and en, set in the profile in turn: profile.set, build() each time
    #   - the build succeeds: returncode 0, no traceback
    #   - the answer file is written: built.written
    #   - public.json holds that language: its "language" is exactly the one set
    # Cheapest wrong change: a check refusing every language but the example's en,
    # failing on fr; or one writing a fixed language, failing the value.
    for language in ('fr', 'en'):
        profile.set(language=language)

        built = build()

        assert built.returncode == 0, (language, built.stderr)
        assert 'Traceback' not in built.stderr, built.stderr
        assert built.written, (language, built.stdout)
        public = json.loads(built.embedded('public.json'))
        assert public['language'] == language, public
