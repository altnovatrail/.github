# shellcheck shell=bash disable=SC2016 # jq's variables and GitHub's expressions stay unexpanded in single quotes.
# The tests of release.yml's steps, each group under its heading; first the step "Check the
# npm package", which holds the archive a release would publish to npm before the GitHub release,
# which is immutable, exists. The registry is the stand-in curl, the dry run the stand-in
# npm-isolated; the archives are made here with tar, laid out as npm pack lays one out, and their
# integrity worked out without openssl, which the step uses.
# shellcheck source=tests/lib.sh
. "${BASH_SOURCE[0]%/*}/lib.sh"

target=0123456789abcdef0123456789abcdef01234567

# The step for @altnovatrail/canvas, of altnovatrail/canvas, at a version without v, 0.1.9 by
# default, with publish as given, true by default, in the run that releases that version: before
# its GitHub release exists. TARGET is the job's, and every step gets it.
npm_check() {
    use_workflow release.yml
    select_step release id=npm
    runner_env GITHUB_REPOSITORY altnovatrail/canvas
    set_env TARGET "$target"
    set_env VERSION "v${1:-0.1.9}"
    ctx steps.version.outputs.released ""
    ctx inputs.npm-package @altnovatrail/canvas
    ctx steps.npm-name.outputs.stem altnovatrail-canvas
    ctx inputs.publish "${2:-true}"
}

# The same in a run of a commit released already as v0.1.9, again or by the button: the number is
# the release's, and VERSION, version || released, is the same.
npm_check_after_release() {
    npm_check
    ctx steps.version.outputs.released v0.1.9
}

# What the step says of a number npm has held, before the release and after it.
gone_before="No release has that number yet, and every release of the line would take it again: raise RELEASE_LINE in the caller's release workflow, so that the next release gets a number npm has never held."
gone_after="The next release, with a new number, publishes the package."
# And of a package unpublished as a whole.
whole="@altnovatrail/canvas was unpublished from the npm registry as a whole, and takes no new version for 24 hours. Then its next version is published by hand, as a first version is, and a trusted publisher set on it again if it has none: npm's documentation does not say whether one outlives the package."

# A package unpublished as a whole, as the registry answers for one (asdasd, aaaaaaa and
# test-unpublish, 2026-11-02): 200, and no versions, but a time with every number it held — 0.1.7
# among them, which unpublished.versions leaves out, as a version unpublished before the rest — and
# unpublished.
tombstone() {
    registry 200 '{_id: "@altnovatrail/canvas", name: "@altnovatrail/canvas", _rev: "5-0",
        time: {created: "2026-10-01T00:00:00.000Z", modified: "2026-10-03T00:00:00.000Z",
            "0.1.7": "2026-10-01T00:00:00.000Z", "0.1.8": "2026-10-02T00:00:00.000Z",
            unpublished: {time: "2026-10-03T00:00:00.000Z", versions: ["0.1.8"]}}}'
}

# The same with a number under unpublished.versions alone, without its time, as none of the three
# had it: spec's step looks there too, and the shared one with it.
tombstone_without_its_time() {
    registry 200 '{_id: "@altnovatrail/canvas", name: "@altnovatrail/canvas", _rev: "5-0",
        time: {created: "2026-10-01T00:00:00.000Z", modified: "2026-10-03T00:00:00.000Z",
            unpublished: {time: "2026-10-03T00:00:00.000Z", versions: ["0.1.6"]}}}'
}

# sha512- and the archive's SHA-512 in base64, as npm writes an integrity.
integrity_of() {
    local hex bytes="" i
    hex=$(sha512sum < "$1")
    hex=${hex%% *}
    for ((i = 0; i < ${#hex}; i += 2)); do
        bytes+="\\x${hex:i:2}"
    done
    printf 'sha512-%s' "$(printf '%b' "$bytes" | base64 -w0)"
}

# The archive of @altnovatrail/canvas at a version, 0.1.9 by default, where the step looks for it:
# package/package.json alone, as npm pack makes one of a package with nothing else, its package.json
# changed by a jq filter. The paths the archive holds, package/package.json by default, may be
# given after the version, from the folder package_file and package_extra fill.
package() {
    local filter=${1:-.} version=${2:-0.1.9}
    shift 2 || shift $#
    mkdir -p "$state/pack/package"
    jq -n --arg v "$version" '{name: "@altnovatrail/canvas", version: $v, repository: {type: "git", url: "git+https://github.com/altnovatrail/canvas.git"}} | '"$filter" \
        > "$state/pack/package/package.json"
    package_tar "$version" "$@"
}

# The same, with a package.json that holds the text given, JSON or not.
package_file() {
    mkdir -p "$state/pack/package"
    printf '%s\n' "$1" > "$state/pack/package/package.json"
    package_tar 0.1.9
}

package_tar() {
    local version=$1
    shift
    if [ "$#" = 0 ]; then set -- package/package.json; fi
    mkdir -p "$step_temp/dist"
    archive="$step_temp/dist/altnovatrail-canvas-$version.tgz"
    tar -czf "$archive" -C "$state/pack" "$@"
    integrity=$(integrity_of "$archive")
}

# The registry's answer: the code, and the packument a jq filter makes of nothing.
registry() {
    stub curl
    jq -n "$2" | curl_answer "$1"
}

# npm's dry run as npm 11 prints it with --json: an object by the package's name, with the file it
# read and its integrity — the archive's unless others are given.
dry_run() {
    stub_in_temp npm-isolated
    jq -n --arg f "${1:-${archive##*/}}" --arg i "${2:-$integrity}" '{"@altnovatrail/canvas": {filename: $f, integrity: $i}}' \
        | stub_stdout npm-isolated
}

assert_registry_asked() {
    assert_calls curl 1
    assert_call curl 1 -sS --proto =https --retry 3 -o "$step_temp/npm-files/packument.json" -w '%{http_code}' \
        'https://registry.npmjs.org/@altnovatrail%2fcanvas?write=true'
}

assert_dry_run() {
    assert_calls npm-isolated 1
    assert_call npm-isolated 1 publish "$archive" --dry-run --json --access public "$@" --loglevel verbose
}

assert_refused_by_the_registry() {
    assert_status 1
    assert_line "$1"
    assert_registry_asked
    assert_calls npm-isolated 0
    refute_output action
}

assert_refused_before_the_registry() {
    assert_status 1
    assert_line "$1"
    assert_calls curl 0
    assert_calls npm-isolated 0
    refute_output action
}

# The check needs npm-isolated, which "Node and npm" writes: the two run on the same condition. The
# harness evaluates no if, so its text is what a change to it has to change here too.
test_npm_check_runs_whenever_node_and_npm_do() {
    use_workflow release.yml
    local check
    check=$(wf_raw '.jobs.release.steps[] | select(.id == "npm") | .if')
    assert_eq "$check" "inputs.npm-package != '' && (steps.version.outputs.version != '' || (inputs.publish && steps.version.outputs.released != ''))" \
        "the if of Check the npm package"
    assert_eq "$check" "$(wf_raw '.jobs.release.steps[] | select(.name == "Node and npm") | .if')" "the if of Node and npm"
}

test_npm_a_new_version_is_read_by_npms_dry_run_without_a_token() {
    npm_check
    package
    registry 200 '{name: "@altnovatrail/canvas", versions: {"0.1.8": {dist: {integrity: "sha512-older"}}}}'
    dry_run
    run_step
    assert_status 0
    assert_line "@altnovatrail/canvas@0.1.9: ${integrity}, publish"
    assert_output action publish
    assert_output tag ""
    assert_output integrity "$integrity"
    assert_output file "$archive"
    assert_registry_asked
    assert_dry_run
    # The job may ask for an OIDC token, so the runner gives the step its variables; npm, which
    # tries the token exchange in a dry run too, must not see them.
    assert_call_record npm-isolated 1 oidc "ACTIONS_ID_TOKEN_REQUEST_URL unset" "ACTIONS_ID_TOKEN_REQUEST_TOKEN unset"
}

test_npm_a_package_the_registry_lacks_stops_a_release() {
    npm_check
    package
    registry 404 '{error: "Not found"}'
    run_step
    assert_status 1
    assert_line "::error::@altnovatrail/canvas is not in the npm registry. Its first version is published by hand and a trusted publisher set on it; only then does a release publish."
    assert_registry_asked
    assert_calls npm-isolated 0
    refute_output action
}

test_npm_a_package_the_registry_lacks_is_read_by_the_dry_run_of_a_trial() {
    npm_check 0.1.9 false
    package
    registry 404 '{error: "Not found"}'
    dry_run
    run_step
    assert_status 0
    assert_line "::notice::@altnovatrail/canvas is not in the npm registry yet, which matters not with publish false."
    assert_output action publish
    assert_output tag ""
    assert_dry_run
}

test_npm_a_version_the_registry_holds_with_this_integrity_is_published_already() {
    npm_check
    package
    registry 200 '{versions: {"0.1.9": {dist: {integrity: "'"$integrity"'"}}}}'
    run_step
    assert_status 0
    assert_line "::notice::@altnovatrail/canvas@0.1.9 is in the npm registry already, with this archive's integrity."
    assert_line "@altnovatrail/canvas@0.1.9: ${integrity}, skip"
    assert_output action skip
    assert_output tag ""
    assert_calls npm-isolated 0
}

# Before the release, every release of the line would take the same number again.
test_npm_a_version_the_registry_holds_with_another_integrity_stops_the_release() {
    npm_check
    package
    registry 200 '{versions: {"0.1.9": {dist: {integrity: "sha512-another"}}}}'
    run_step
    assert_refused_by_the_registry "::error::@altnovatrail/canvas@0.1.9 is in the npm registry with the integrity sha512-another, and this archive's is ${integrity}. npm never takes a version back. ${gone_before}"
}

test_npm_another_integrity_after_the_release_leaves_the_package_to_the_next_release() {
    npm_check_after_release
    package
    registry 200 '{versions: {"0.1.9": {dist: {integrity: "sha512-another"}}}}'
    run_step
    assert_refused_by_the_registry "::error::@altnovatrail/canvas@0.1.9 is in the npm registry with the integrity sha512-another, and this archive's is ${integrity}. npm never takes a version back. ${gone_after}"
}

# The registry keeps in time every number it has given out, the unpublished ones too, which
# versions no longer holds (ua-parser-js's 0.7.29, 2026-11-01).
test_npm_a_number_npm_held_and_unpublished_stops_the_release() {
    npm_check
    package
    registry 200 '{versions: {"0.1.8": {}}, time: {created: "2026-10-01T00:00:00.000Z", modified: "2026-10-03T00:00:00.000Z", "0.1.8": "2026-10-01T00:00:00.000Z", "0.1.9": "2026-10-02T00:00:00.000Z"}}'
    run_step
    assert_refused_by_the_registry "::error::@altnovatrail/canvas@0.1.9 was in the npm registry and was unpublished, and npm never takes a number it has held. ${gone_before}"
}

test_npm_a_number_npm_held_and_unpublished_after_the_release_leaves_the_package_to_the_next_release() {
    npm_check_after_release
    package
    registry 200 '{versions: {}, time: {"0.1.9": "2026-10-02T00:00:00.000Z"}}'
    run_step
    assert_refused_by_the_registry "::error::@altnovatrail/canvas@0.1.9 was in the npm registry and was unpublished, and npm never takes a number it has held. ${gone_after}"
}

# A trial would go through and leave a release that npm refuses to the next run that publishes.
test_npm_a_number_npm_held_and_unpublished_stops_a_trial_too() {
    npm_check 0.1.9 false
    package
    registry 200 '{versions: {}, time: {"0.1.9": "2026-10-02T00:00:00.000Z"}}'
    run_step
    assert_refused_by_the_registry "::error::@altnovatrail/canvas@0.1.9 was in the npm registry and was unpublished, and npm never takes a number it has held. ${gone_before}"
}

# A version that versions holds is not an unpublished one, whatever its dist lacks: one with no
# integrity, as a version from before npm wrote them has, is another archive than this one.
test_npm_a_version_the_registry_holds_with_no_integrity_stops_the_release() {
    npm_check
    package
    registry 200 '{versions: {"0.1.9": {dist: {shasum: "0123456789abcdef0123456789abcdef01234567"}}}, time: {"0.1.9": "2026-10-02T00:00:00.000Z"}}'
    run_step
    assert_refused_by_the_registry "::error::@altnovatrail/canvas@0.1.9 is in the npm registry with the integrity none, and this archive's is ${integrity}. npm never takes a version back. ${gone_before}"
}

test_npm_the_times_of_other_versions_leave_a_new_number_new() {
    npm_check
    package
    registry 200 '{versions: {"0.1.8": {}}, time: {created: "2026-10-01T00:00:00.000Z", modified: "2026-10-01T00:00:00.000Z", "0.1.8": "2026-10-01T00:00:00.000Z"}}'
    dry_run
    run_step
    assert_status 0
    assert_output action publish
    assert_output tag ""
    assert_dry_run
}

# Before its release and after it alike: the package has to come back by hand first.
test_npm_a_package_unpublished_as_a_whole_stops_a_release() {
    local check
    for check in npm_check npm_check_after_release; do
        "$check"
        package
        tombstone
        run_step
        assert_refused_by_the_registry "::error::${whole} Only then does a release publish."
    done
}

# A package published again keeps no time.unpublished (pokemon-assets, 2026-11-01); if one ever
# did, its versions would still say it is back.
test_npm_a_package_with_versions_beside_an_unpublished_is_no_package_unpublished_as_a_whole() {
    npm_check
    package
    registry 200 '{versions: {"0.1.8": {}}, time: {"0.1.8": "2026-10-04T00:00:00.000Z", unpublished: {time: "2026-10-03T00:00:00.000Z", versions: ["0.1.7"]}}}'
    dry_run
    run_step
    assert_status 0
    assert_output action publish
    assert_output tag ""
    assert_dry_run
}

test_npm_a_package_unpublished_as_a_whole_is_read_by_the_dry_run_of_a_trial() {
    npm_check 0.1.9 false
    package
    tombstone
    dry_run
    run_step
    assert_status 0
    assert_line "::notice::@altnovatrail/canvas was unpublished from the npm registry as a whole, which matters not with publish false."
    assert_output action publish
    assert_output tag ""
    assert_dry_run
}

# Its numbers are gone like any other's: those its unpublished lists, those unpublished before, and
# one its unpublished would list without a time. The error says both what the number needs and what
# the package needs, in a trial, before the release and after it.
test_npm_a_number_of_a_package_unpublished_as_a_whole_is_gone_too() {
    local version
    for version in 0.1.8 0.1.7; do
        npm_check "$version" false
        package . "$version"
        tombstone
        run_step
        assert_refused_by_the_registry "::error::@altnovatrail/canvas@${version} was in the npm registry and was unpublished, and npm never takes a number it has held. ${gone_before} ${whole}"
    done
    npm_check 0.1.6
    package . 0.1.6
    tombstone_without_its_time
    run_step
    assert_refused_by_the_registry "::error::@altnovatrail/canvas@0.1.6 was in the npm registry and was unpublished, and npm never takes a number it has held. ${gone_before} ${whole}"
    npm_check_after_release
    ctx steps.version.outputs.released v0.1.8
    set_env VERSION v0.1.8
    package . 0.1.8
    tombstone
    run_step
    assert_refused_by_the_registry "::error::@altnovatrail/canvas@0.1.8 was in the npm registry and was unpublished, and npm never takes a number it has held. ${gone_after} ${whole}"
}

test_npm_a_version_below_the_highest_goes_out_as_previous() {
    npm_check
    package
    registry 200 '{versions: {"0.1.8": {}, "0.2.0": {}}}'
    dry_run
    run_step
    assert_status 0
    assert_line "@altnovatrail/canvas@0.1.9: ${integrity}, publish, tag previous"
    assert_output action publish
    assert_output tag previous
    assert_dry_run --tag previous
}

# Numbers, not text: 0.10.0 is above 0.9.0, though "0.10.0" sorts below "0.9.0".
test_npm_a_version_above_the_highest_by_its_numbers_goes_out_as_latest() {
    npm_check 0.10.0
    package . 0.10.0
    registry 200 '{versions: {"0.9.0": {}}}'
    dry_run
    run_step
    assert_status 0
    assert_output tag ""
    assert_dry_run
}

# The highest of several by their numbers, too: by text, 0.9.0 would be the highest.
test_npm_a_version_below_the_highest_by_its_numbers_goes_out_as_previous() {
    npm_check 0.9.5
    package . 0.9.5
    registry 200 '{versions: {"0.9.0": {}, "0.10.0": {}}}'
    dry_run
    run_step
    assert_status 0
    assert_output tag previous
    assert_dry_run --tag previous
}

test_npm_deprecated_versions_and_prereleases_are_not_the_highest() {
    npm_check
    package
    registry 200 '{versions: {"0.1.8": {}, "1.0.0": {deprecated: "a mistake"}, "2.0.0-rc.1": {}, "0.0.0-stage": {}}}'
    dry_run
    run_step
    assert_status 0
    assert_output tag ""
    assert_dry_run
}

test_npm_a_packument_with_no_versions_is_a_new_version() {
    npm_check
    package
    registry 200 '{name: "@altnovatrail/canvas"}'
    dry_run
    run_step
    assert_status 0
    assert_output action publish
    assert_output tag ""
    assert_dry_run
}

test_npm_a_registry_that_fails_stops_the_release() {
    npm_check
    package
    registry 500 '{error: "Internal Server Error"}'
    run_step
    assert_status 1
    assert_line "::error::The npm registry answered 500 for @altnovatrail/canvas."
    assert_calls npm-isolated 0
}

# curl's own failure ends the step by set -e, with curl's status.
test_npm_a_registry_out_of_reach_stops_the_release() {
    npm_check
    package
    stub curl
    curl_offline
    run_step
    assert_status 7
    assert_registry_asked
    assert_calls npm-isolated 0
    refute_output action
}

test_npm_a_packument_that_is_no_json_stops_the_release() {
    npm_check
    package
    stub curl
    printf '<html>\n' | curl_answer 200
    run_step
    assert_status 5
    assert_has "jq: parse error"
    assert_calls npm-isolated 0
    refute_output action
}

test_npm_an_archive_that_is_missing_stops_the_release() {
    npm_check
    run_step
    assert_refused_before_the_registry "::error::The release's files hold no altnovatrail-canvas-0.1.9.tgz, the archive npm pack makes of @altnovatrail/canvas 0.1.9."
}

test_npm_an_archive_that_is_a_link_stops_the_release() {
    npm_check
    package
    mv "$archive" "$state/elsewhere.tgz"
    ln -s "$state/elsewhere.tgz" "$archive"
    run_step
    assert_refused_before_the_registry "::error::The release's files hold no altnovatrail-canvas-0.1.9.tgz, the archive npm pack makes of @altnovatrail/canvas 0.1.9."
}

test_npm_an_archive_that_is_no_gzip_stops_the_release() {
    npm_check
    mkdir -p "$step_temp/dist"
    printf 'no archive\n' > "$step_temp/dist/altnovatrail-canvas-0.1.9.tgz"
    run_step
    assert_status 2
    assert_has "not in gzip format"
    assert_calls curl 0
    refute_output action
}

test_npm_an_archive_with_an_entry_outside_package_stops_the_release() {
    npm_check
    mkdir -p "$state/pack/other"
    printf 'x\n' > "$state/pack/other/file"
    package . 0.1.9 package/package.json other/file
    assert_eq "$(tar -tzf "$archive")" $'package/package.json\nother/file' "the archive's entries"
    run_step
    assert_refused_before_the_registry "::error::altnovatrail-canvas-0.1.9.tgz is no archive npm pack makes: every entry lies under package/, with one package/package.json."
}

test_npm_an_archive_with_two_package_jsons_stops_the_release() {
    npm_check
    package . 0.1.9 package/package.json package/package.json
    assert_eq "$(tar -tzf "$archive" | grep -cx package/package.json)" 2 "the package.json entries of the archive"
    run_step
    assert_refused_before_the_registry "::error::altnovatrail-canvas-0.1.9.tgz is no archive npm pack makes: every entry lies under package/, with one package/package.json."
}

test_npm_a_package_json_that_is_no_json_object_stops_the_release() {
    local text
    npm_check
    for text in 'no json' '["@altnovatrail/canvas"]' '"@altnovatrail/canvas"'; do
        package_file "$text"
        run_step
        assert_refused_before_the_registry "::error::The package.json of altnovatrail-canvas-0.1.9.tgz is no JSON object."
    done
}

test_npm_another_package_or_version_stops_the_release() {
    npm_check
    package '.name = "@altnovatrail/other"'
    run_step
    assert_refused_before_the_registry "::error::altnovatrail-canvas-0.1.9.tgz holds @altnovatrail/other@0.1.9, not @altnovatrail/canvas@0.1.9: the release's number, without v, is the package's version."
    package '.version = "0.0.0"'
    run_step
    assert_refused_before_the_registry "::error::altnovatrail-canvas-0.1.9.tgz holds @altnovatrail/canvas@0.0.0, not @altnovatrail/canvas@0.1.9: the release's number, without v, is the package's version."
}

test_npm_a_package_that_would_change_how_npm_publishes_it_stops_the_release() {
    local filter
    npm_check
    for filter in '.private = true' '.publishConfig = {}' '.tag = "next"'; do
        package "$filter"
        run_step
        assert_refused_before_the_registry "::error::The package.json of altnovatrail-canvas-0.1.9.tgz is private, or has a publishConfig or a tag of its own, which would change how npm publishes it."
    done
}

test_npm_a_package_that_says_it_is_not_private_is_published() {
    npm_check
    package '.private = false'
    registry 200 '{versions: {}}'
    dry_run
    run_step
    assert_status 0
    assert_output action publish
}

test_npm_a_repository_that_is_no_object_with_this_repositorys_url_stops_the_release() {
    local filter url
    npm_check
    for filter in '.repository = "github:altnovatrail/canvas"' '.repository = {type: "git"}' \
        'del(.repository)' '.repository.url = "git+https://github.com/altnovatrail/other.git"'; do
        url=""
        if [[ $filter == *other* ]]; then url=https://github.com/altnovatrail/other; fi
        package "$filter"
        run_step
        assert_refused_before_the_registry "::error::The package.json of altnovatrail-canvas-0.1.9.tgz names its repository as \"${url}\", not as an object whose url is git+https://github.com/altnovatrail/canvas.git: the registry refuses provenance from another repository."
    done
}

test_npm_a_repository_url_without_git_plus_or_dot_git_is_this_repository() {
    npm_check
    package '.repository.url = "https://github.com/altnovatrail/canvas"'
    registry 200 '{versions: {}}'
    dry_run
    run_step
    assert_status 0
    assert_output action publish
}

test_npm_a_dry_run_that_fails_stops_the_release() {
    npm_check
    package
    registry 200 '{versions: {}}'
    dry_run
    stub_exit npm-isolated 1
    run_step
    assert_status 1
    assert_dry_run
    refute_output action
}

test_npm_a_dry_run_that_reads_another_file_or_integrity_stops_the_release() {
    local answer
    npm_check
    package
    registry 200 '{versions: {}}'
    stub_in_temp npm-isolated
    for answer in '{"@altnovatrail/canvas": {filename: "other.tgz", integrity: $i}}' \
        '{"@altnovatrail/canvas": {filename: $f, integrity: "sha512-another"}}' \
        '{"@altnovatrail/other": {filename: $f, integrity: $i}}' '{}' '"npm error"'; do
        jq -n --arg f "${archive##*/}" --arg i "$integrity" "$answer" | stub_stdout npm-isolated
        run_step
        assert_status 1
        assert_line "::error::npm's dry run did not read altnovatrail-canvas-0.1.9.tgz with the integrity ${integrity}."
        assert_dry_run
        refute_output action
    done
    printf 'npm notice no json at all\n' | stub_stdout npm-isolated
    run_step
    assert_status 1
    assert_line "::error::npm's dry run did not read altnovatrail-canvas-0.1.9.tgz with the integrity ${integrity}."
}

# The tests of the identity the signature will carry and of spec's release-verify, asked ahead and
# on a run again. The recipe runs by the real toolchain.sh of the spec submodule, which
# starts the stand-in docker: what a case holds is the call that would reach the container.

shared_pin=altnovatrail/.github/.github/workflows/release.yml@c1b848779d9f1d73817ca078a7cba3664632f03b

# The identity step of altnovatrail/canvas: the caller's workflow and this one's pin as given, by
# default release.yml on main and the SHA of v0.1.11.
identity() {
    use_workflow release.yml
    select_step release 'name=The identity the signature will carry'
    runner_env GITHUB_REPOSITORY altnovatrail/canvas
    set_env TARGET "$target"
    ctx github.workflow_ref "${1:-altnovatrail/canvas/.github/workflows/release.yml@refs/heads/main}"
    ctx job.workflow_ref "${2:-$shared_pin}"
}

# spec's script where the steps run it from, spec/tools/toolchain/toolchain.sh of the checkout, which
# copy spec/ of: the submodule's own, byte for byte, beside an empty justfile, which the stand-in
# docker never reads. A README.md beside spec/ is what the copy must leave out.
spec_script() {
    mkdir -p "$step_workspace/spec/tools/toolchain"
    install -m 755 "$HARNESS_ROOT/spec/tools/toolchain/toolchain.sh" "$step_workspace/spec/tools/toolchain/toolchain.sh"
    : > "$step_workspace/spec/justfile"
    : > "$step_workspace/README.md"
}

# The call toolchain.sh makes of docker for spec's recipe, run from the copy of the checkout in
# RUNNER_TEMP named first: the arguments of just after it.
assert_recipe_call() {
    local copy
    copy=$(cd -- "$step_temp/$1" && pwd -P)
    assert_eq "$(ls -A "$copy")" spec "what the copy of $1 holds"
    shift
    assert_calls docker 1
    assert_call docker 1 run --rm --user "$(id -u):$(id -g)" --env HOME=/tmp --volume "$copy:/work" \
        --volume "$step_temp:$step_temp:ro" --workdir /work novatrail-toolchain just -f spec/justfile "$@"
}

# The probe of the release that is about to come out as v0.1.9.
probe() {
    use_workflow release.yml
    select_step release "name=spec's release-verify, asked ahead"
    runner_env GITHUB_REPOSITORY altnovatrail/canvas
    set_env TARGET "$target"
    ctx steps.npm-name.outputs.stem altnovatrail-canvas
    ctx steps.version.outputs.version v0.1.9
    spec_script
    stub docker
}

# The run again of v0.1.9, released already, whose release holds the files release_files gives.
npm_again() {
    use_workflow release.yml
    select_step release 'name=The npm package of the release'
    runner_env GITHUB_REPOSITORY altnovatrail/canvas
    set_env TARGET "$target"
    ctx github.token a-stand-in-github-token
    ctx steps.npm-name.outputs.stem altnovatrail-canvas
    ctx steps.version.outputs.released v0.1.9
    spec_script
    stub gh
    stub docker
}

release_files() {
    mkdir -p "$state/stub/gh-release"
    local name
    for name in "$@"; do
        printf 'the bytes of %s\n' "$name" > "$state/stub/gh-release/$name"
    done
}

assert_downloaded() {
    assert_call gh 1 release download v0.1.9 --repo altnovatrail/canvas --dir "$step_temp/dist" \
        --pattern altnovatrail-canvas-0.1.9.tgz --pattern altnovatrail-canvas-0.1.9.tgz.sigstore.json
}

again_archive=altnovatrail-canvas-0.1.9.tgz

test_identity_runs_only_when_the_run_publishes() {
    use_workflow release.yml
    assert_eq "$(wf_raw '.jobs.release.steps[] | select(.name == "The identity the signature will carry") | .if')" \
        inputs.publish "the if of The identity the signature will carry"
}

test_identity_of_release_yml_on_main_at_a_sha_lets_the_run_go_on() {
    identity
    run_step
    assert_status 0
    refute_has "::error::"
}

test_identity_of_another_workflow_of_the_caller_stops_the_run() {
    local ref
    for ref in altnovatrail/canvas/.github/workflows/publish.yml@refs/heads/main \
        altnovatrail/canvas/.github/workflows/release.yml@refs/heads/next \
        altnovatrail/canvas/.github/workflows/release.yaml@refs/heads/main; do
        identity "$ref"
        run_step
        assert_status 1
        assert_line "::error::The caller's workflow is ${ref}, not altnovatrail/canvas/.github/workflows/release.yml@refs/heads/main. A consumer's release-verify refuses a file whose certificate names another workflow of the caller, and a release's files are immutable: release from .github/workflows/release.yml on main."
    done
}

test_identity_of_this_workflow_pinned_by_a_branch_a_tag_a_short_sha_or_from_elsewhere_stops_the_run() {
    local pin
    for pin in someone/.github/.github/workflows/release.yml@c1b848779d9f1d73817ca078a7cba3664632f03b \
        altnovatrail/.github/.github/workflows/go.yml@c1b848779d9f1d73817ca078a7cba3664632f03b \
        altnovatrail/.github/.github/workflows/release.yml@refs/heads/main \
        altnovatrail/.github/.github/workflows/release.yml@refs/tags/v0.1.11 \
        altnovatrail/.github/.github/workflows/release.yml@c1b8487 \
        altnovatrail/.github/.github/workflows/release.yml@C1B848779D9F1D73817CA078A7CBA3664632F03B; do
        identity "" "$pin"
        run_step
        assert_status 1
        assert_line "::error::The caller pins this workflow as ${pin}, not as altnovatrail/.github's .github/workflows/release.yml at a commit's SHA. The signature would name that ref, and a consumer's release-verify lets in this workflow at the SHA of a release of .github alone: pin it by the SHA of a release, with its version beside it."
    done
}

test_probe_runs_when_a_release_with_an_npm_package_comes_out() {
    use_workflow release.yml
    assert_eq "$(wf_raw ".jobs.release.steps[] | select(.name == \"spec's release-verify, asked ahead\") | .if")" \
        "inputs.npm-package != '' && steps.version.outputs.version != ''" "the if of spec's release-verify, asked ahead"
}

test_probe_asks_just_to_parse_the_call_a_run_again_makes() {
    probe
    run_step
    assert_status 0
    assert_recipe_call release-verify-probe --dry-run release-verify canvas v0.1.9 "$step_temp/dist/$again_archive"
}

test_probe_of_a_spec_without_the_recipe_stops_the_release() {
    probe
    stub_exit docker 1
    run_step
    assert_status 1
    assert_line "::error::The dry run of spec's release-verify, with the arguments a run again of this release gives it — the repository, the tag and the archive — failed; the lines above say why. A run again checks the npm package by that recipe, which spec ships from v0.6.0: move spec/ to v0.6.0 or newer, then run the release again."
    assert_recipe_call release-verify-probe --dry-run release-verify canvas v0.1.9 "$step_temp/dist/$again_archive"
}

test_npm_again_runs_on_a_run_again_that_publishes_and_needs_no_cosign() {
    use_workflow release.yml
    assert_eq "$(wf_raw '.jobs.release.steps[] | select(.name == "The npm package of the release") | .if')" \
        "inputs.npm-package != '' && inputs.publish && steps.version.outputs.released != ''" "the if of The npm package of the release"
    assert_eq "$(wf_raw '.jobs.release.steps[] | select(.name == "cosign") | .if')" \
        "steps.version.outputs.version != ''" "the if of cosign"
}

test_npm_again_hands_the_archive_release_verify_lets_in_to_npm() {
    npm_again
    release_files "$again_archive" "$again_archive.sigstore.json"
    run_step
    assert_status 0
    assert_calls gh 2
    assert_downloaded
    assert_call gh 2 release verify-asset v0.1.9 "$step_temp/dist/$again_archive" --repo altnovatrail/canvas
    assert_recipe_call release-verify release-verify canvas v0.1.9 "$step_temp/dist/$again_archive"
    # The token is the step's, for gh: the script that starts the container never has it.
    assert_call_record docker 1 token "GH_TOKEN unset"
    assert_eq "$(cat "$step_temp/dist/$again_archive")" "the bytes of $again_archive" "the archive npm gets"
}

test_npm_again_of_an_archive_release_verify_refuses_stops_before_npm() {
    npm_again
    release_files "$again_archive" "$again_archive.sigstore.json"
    stub_exit docker 1
    run_step
    assert_status 1
    assert_line "::error::spec's release-verify refused ${again_archive} of v0.1.9; the lines above say why, and nothing goes to npm. If Sigstore, GitHub or the npm registry could not be read, run the job again."
    assert_recipe_call release-verify release-verify canvas v0.1.9 "$step_temp/dist/$again_archive"
}

test_npm_again_of_a_release_without_the_archive_or_its_bundle_stops_before_any_check() {
    local name
    for name in "$again_archive" "$again_archive.sigstore.json" ""; do
        npm_again
        rm -rf "$state/stub/gh-release" "$step_temp/dist"
        if [ -n "$name" ]; then release_files "$name"; fi
        run_step
        assert_status 1
        assert_line "::error::v0.1.9 holds no ${again_archive} with its bundle ${again_archive}.sigstore.json to publish to npm."
        assert_calls gh 1
        assert_downloaded
        assert_calls docker 0
    done
}

test_npm_again_of_an_archive_whose_attestation_fails_stops_before_the_signature() {
    npm_again
    release_files "$again_archive" "$again_archive.sigstore.json"
    stub_exit gh-verify-asset 1
    run_step
    assert_status 1
    assert_calls gh 2
    assert_calls docker 0
}

# The tests of previous-file: its name, the previous release's file checked by release-verify, and
# the build it is handed to. The recipe runs by the real toolchain.sh, as above. The
# build gets a git repository of its own, whose archive is what it builds, and the stand-in docker
# writes into dist/ what stub/docker-dist holds.

index=module-index.json

# The name step, for previous-file as given.
previous_name() {
    use_workflow release.yml
    select_step release "name=The name of previous-file"
    set_env TARGET "$target"
    ctx inputs.previous-file "$1"
}

# The step for altnovatrail/modules with previous-file module-index.json, in the run that releases
# v0.1.9 after the release given, v0.1.8 by default and none when "".
previous_step() {
    use_workflow release.yml
    select_step release id=previous
    runner_env GITHUB_REPOSITORY altnovatrail/modules
    set_env TARGET "$target"
    ctx github.token a-stand-in-github-token
    ctx inputs.previous-file "$index"
    ctx steps.version.outputs.previous "${1-v0.1.8}"
    ctx steps.version.outputs.version v0.1.9
    spec_script
    stub gh
    stub docker
}

assert_previous_downloaded() {
    assert_call gh 1 release download v0.1.8 --repo altnovatrail/modules --dir "$step_temp/previous-release" \
        --pattern "$index" --pattern "$index.sigstore.json"
}

assert_nothing_for_the_build() {
    assert_eq "$(if [ -e "$step_temp/previous" ]; then echo there; else echo none; fi)" none "the folder the build mounts"
}

# The step "Build the files" of altnovatrail/modules, releasing v0.1.9, with previous-file as given,
# module-index.json by default and none when "", after a previous step that handed what is given:
# file by default, none at the first release, nothing when "". TARGET is the commit of a repository
# of its own in the workspace, a Dockerfile alone, which git archive hands the build. The stand-in
# docker writes module-index.json and modules.tar into dist/, unless dist_files says otherwise.
build() {
    use_workflow release.yml
    select_step release 'name=Build the files'
    ctx inputs.previous-file "${1-$index}"
    ctx steps.previous.outputs.handed "${2-file}"
    ctx steps.version.outputs.version v0.1.9
    if [ ! -d "$step_workspace/.git" ]; then
        mkdir -p "$step_workspace/.devcontainer"
        printf 'FROM scratch AS toolchain\n' > "$step_workspace/.devcontainer/Dockerfile"
        git -C "$step_workspace" init -q
        git -C "$step_workspace" add .devcontainer/Dockerfile
        git -C "$step_workspace" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false \
            commit -q -m tree
    fi
    set_env TARGET "$(git -C "$step_workspace" rev-parse HEAD)"
    stub docker
    dist_files "$index" modules.tar
}

dist_files() {
    rm -rf "$state/stub/docker-dist"
    mkdir -p "$state/stub/docker-dist"
    local name
    for name in "$@"; do
        printf 'the bytes of %s\n' "$name" > "$state/stub/docker-dist/$name"
    done
}

# The calls of docker a build makes: the stage of the tree, toolchain or by STAGE, then release-files
# in it, with the volumes and the arguments of just given after the tree's.
assert_built() {
    assert_calls docker 2
    assert_call docker 1 build --target "${STAGE:-toolchain}" --tag release-toolchain -
    assert_call_stdin docker 1 "$step_workspace/.devcontainer/Dockerfile"
    local -a volumes=()
    while [ "$1" != -- ]; do
        volumes+=("$1")
        shift
    done
    shift
    assert_call docker 2 run --rm --user "$(id -u):$(id -g)" --env HOME=/tmp --volume "$step_temp/tree:/work" \
        "${volumes[@]}" --workdir /work release-toolchain just release-files "$@"
}

test_previous_runs_when_a_release_with_previous_file_comes_out() {
    use_workflow release.yml
    assert_eq "$(wf_raw '.jobs.release.steps[] | select(.name == "The name of previous-file") | .if')" \
        "inputs.previous-file != ''" "the if of The name of previous-file"
    assert_eq "$(wf_raw '.jobs.release.steps[] | select(.id == "previous") | .if')" \
        "inputs.previous-file != '' && steps.version.outputs.version != ''" "the if of The previous release's file"
    assert_eq "$(wf_raw '.jobs.release.steps[] | select(.name == "Build the files") | .if')" \
        "steps.version.outputs.version != ''" "the if of Build the files"
}

test_previous_hands_the_build_the_file_release_verify_lets_in() {
    previous_step
    release_files "$index" "$index.sigstore.json"
    run_step
    assert_status 0
    assert_calls gh 2
    assert_previous_downloaded
    assert_call gh 2 release verify-asset v0.1.8 "$step_temp/previous-release/$index" --repo altnovatrail/modules
    assert_recipe_call previous-verify release-verify modules v0.1.8 "$step_temp/previous-release/$index"
    # The token is the step's, for gh: the script that starts the container never has it.
    assert_call_record docker 1 token "GH_TOKEN unset"
    assert_eq "$(ls -A "$step_temp/previous")" "$index" "what the folder the build mounts holds"
    assert_eq "$(cat "$step_temp/previous/$index")" "the bytes of $index" "the file release-files gets"
    assert_output handed file
}

test_previous_of_a_file_release_verify_refuses_stops_before_the_build() {
    previous_step
    release_files "$index" "$index.sigstore.json"
    stub_exit docker 1
    run_step
    assert_status 1
    assert_line "::error::spec's release-verify refused ${index} of v0.1.8; the lines above say why, and nothing is built on it. If Sigstore, GitHub or the npm registry could not be read, run the job again."
    assert_recipe_call previous-verify release-verify modules v0.1.8 "$step_temp/previous-release/$index"
    assert_nothing_for_the_build
    refute_output handed
}

test_previous_of_a_release_without_the_file_or_its_bundle_stops_before_any_check() {
    local name
    for name in "$index" "$index.sigstore.json" ""; do
        previous_step
        rm -rf "$state/stub/gh-release" "$step_temp/previous-verify" "$step_temp/previous-release"
        if [ -n "$name" ]; then release_files "$name"; fi
        run_step
        assert_status 1
        assert_line "::error::v0.1.8 holds no ${index} with its bundle ${index}.sigstore.json, or gh could not download them; the lines above say which. release-files builds v0.1.9 on that file, and one that cannot be read stops the release."
        assert_calls gh 1
        assert_previous_downloaded
        assert_calls docker 0
        assert_nothing_for_the_build
        refute_output handed
    done
}

test_previous_of_a_file_whose_attestation_fails_stops_before_the_signature() {
    previous_step
    release_files "$index" "$index.sigstore.json"
    stub_exit gh-verify-asset 1
    run_step
    assert_status 1
    assert_line "::error::The attestation of v0.1.8 does not hold for its ${index}; the lines above say why, and nothing is built on it."
    assert_calls gh 2
    assert_calls docker 0
    assert_nothing_for_the_build
    refute_output handed
}

test_previous_at_the_first_release_asks_just_for_the_recipe_and_nothing_of_github() {
    previous_step ""
    run_step
    assert_status 0
    assert_line "::notice::v0.1.9 is the first release, with no ${index} before it: release-files gets an empty second argument."
    assert_calls gh 0
    assert_recipe_call previous-verify --dry-run release-verify modules v0.1.9 "$step_temp/previous-release/$index"
    assert_call_record docker 1 token "GH_TOKEN unset"
    assert_nothing_for_the_build
    assert_output handed none
}

test_previous_at_the_first_release_of_a_spec_without_the_recipe_stops_the_release() {
    previous_step ""
    stub_exit docker 1
    run_step
    assert_status 1
    assert_line "::error::The dry run of spec's release-verify, with the arguments the release after this one gives it for ${index}, failed; the lines above say why. A release checks the previous release's file by that recipe, which spec ships from v0.6.0: move spec/ to v0.6.0 or newer, then run the release again."
    assert_calls gh 0
    refute_output handed
}

test_previous_name_of_a_file_of_a_release_lets_the_run_go_on() {
    local name
    for name in "$index" SHA256SUMS modules_0.1+x.tar.gz; do
        previous_name "$name"
        run_step
        assert_status 0
        refute_has "::error::"
    done
}

test_previous_name_no_file_of_a_release_takes_stops_the_run() {
    local name
    for name in index/module-index.json .module-index.json -module-index.json "module index.json" \
        "$index.sigstore.json"; do
        previous_name "$name"
        run_step
        assert_status 1
        assert_line "::error::previous-file is \"${name}\": a file of a release is named with letters, digits, . _ + -, and a bundle .sigstore.json is the release's own."
    done
}

test_build_without_previous_file_hands_release_files_the_version_alone() {
    build "" ""
    run_step
    assert_status 0
    assert_built -- v0.1.9
    assert_eq "$(ls -A "$step_temp/dist")" "$(printf '%s\n' "$index" modules.tar)" "the files of the release"
}

# The tree's Dockerfile with the stage toolchain-core, by the FROM line spec's toolchain.sh finds it
# by, in any case: the release builds that stage alone.
test_build_builds_the_core_of_the_tree_where_its_dockerfile_has_one() {
    local dockerfile
    for dockerfile in 'FROM scratch AS toolchain-core\nFROM toolchain-core AS toolchain\nRUN true\n' \
        'from scratch as Toolchain-Core  \nfrom toolchain-core as toolchain\n'; do
        rm -rf -- "$step_workspace/.git" "$step_workspace/.devcontainer" "$step_temp/tree" "$step_temp/dist"
        mkdir -p "$step_workspace/.devcontainer"
        printf '%b' "$dockerfile" > "$step_workspace/.devcontainer/Dockerfile"
        git -C "$step_workspace" init -q
        git -C "$step_workspace" add .devcontainer/Dockerfile
        git -C "$step_workspace" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false \
            commit -q -m tree
        build "" ""
        run_step
        assert_status 0
        STAGE=toolchain-core assert_built -- v0.1.9
    done
}

# A stage whose name only begins with toolchain-core is not the core.
test_build_builds_toolchain_where_the_dockerfile_has_no_core() {
    mkdir -p "$step_workspace/.devcontainer"
    printf 'FROM scratch AS toolchain-core-old\nFROM scratch AS toolchain\n' > "$step_workspace/.devcontainer/Dockerfile"
    git -C "$step_workspace" init -q
    git -C "$step_workspace" add .devcontainer/Dockerfile
    git -C "$step_workspace" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false commit -q -m tree
    build "" ""
    run_step
    assert_status 0
    assert_built -- v0.1.9
}

# spec's script builds the core for the steps that run spec's recipes.
test_release_works_the_version_out_in_the_core() {
    use_workflow release.yml
    assert_eq "$(wf_raw '.jobs.release.steps[] | select(.id == "version") | .env.TOOLCHAIN_STAGE')" toolchain-core "the stage of spec's script"
}

test_build_hands_release_files_the_previous_file_read_only() {
    build
    run_step
    assert_status 0
    assert_built --volume "$step_temp/previous:/previous:ro" -- v0.1.9 "/previous/$index"
    assert_eq "$(ls -A "$step_temp/dist")" "$(printf '%s\n' "$index" modules.tar)" "the files of the release"
}

test_build_at_the_first_release_hands_release_files_an_empty_second_argument() {
    build "$index" none
    run_step
    assert_status 0
    assert_built -- v0.1.9 ""
}

test_build_with_previous_file_but_nothing_handed_stops_before_release_files() {
    build "$index" ""
    run_step
    assert_status 1
    assert_line "::error::The previous release's file handed release-files nothing, though previous-file names ${index}: nothing is built without it."
    assert_calls docker 1
}

test_build_whose_files_hold_no_file_of_previous_files_name_stops_the_release() {
    local handed
    for handed in file none; do
        build "$index" "$handed"
        rm -rf "$step_temp/tree" "$step_temp/dist"
        dist_files modules.tar
        run_step
        assert_status 1
        assert_line "::error::release-files wrote no ${index} into dist/, which previous-file names: the release after this one builds on it, and a release's files are immutable."
        assert_eq "$(if [ -e "$step_temp/dist" ]; then echo there; else echo none; fi)" none "the files of the release"
    done
}

test_build_that_writes_nothing_stops_the_release() {
    build "" ""
    rm -rf "$state/stub/docker-dist"
    run_step
    assert_status 1
    assert_line "::error::release-files wrote nothing into dist/, or dist/ is a link."
}

# The tests of "Publish to npm", which waits for the registry in rounds. The registry is
# the stand-in curl, with answers of its own for the packument and for the archive, and sleep a
# stand-in that only writes its calls down: the rounds run in no time, and the twenty minutes of
# the clock are the 120 rounds here, since a stand-in cannot move SECONDS.

publish_packument_url='https://registry.npmjs.org/@altnovatrail%2fcanvas?write=true'
publish_archive_url='https://registry.npmjs.org/@altnovatrail/canvas/-/canvas-0.1.9.tgz'

# The step for @altnovatrail/canvas 0.1.9, in a run that publishes the archive package makes, with
# the action and the tag of the check before it, publish and none by default, and the registry and
# npm as the case then gives them.
publish_step() {
    package
    use_workflow release.yml
    select_step release 'name=Publish to npm'
    runner_env GITHUB_REPOSITORY altnovatrail/canvas
    set_env TARGET "$target"
    set_env VERSION v0.1.9
    ctx inputs.npm-package @altnovatrail/canvas
    ctx steps.npm.outputs.action "${1:-publish}"
    ctx steps.npm.outputs.tag "${2:-}"
    ctx steps.npm.outputs.integrity "$integrity"
    ctx steps.npm.outputs.file "$archive"
    ctx github.workflow_ref altnovatrail/canvas/.github/workflows/release.yml@refs/heads/main
    stub curl
    stub sleep
    stub_in_temp npm-isolated
}

# One more answer of the packument: 404 without the version, or 200 with it, its integrity and its
# tarball as given, the archive's and the registry's by default, and its provenance.
packument_without() {
    jq -n '{error: "Not found"}' | curl_answer_at "$publish_packument_url" 404
}

packument_with() {
    jq -n --arg i "${1:-$integrity}" --arg t "${2:-$publish_archive_url}" \
        '{name: "@altnovatrail/canvas", versions: {"0.1.9": {dist: {integrity: $i, tarball: $t,
            attestations: {provenance: {predicateType: "https://slsa.dev/provenance/v1"}}}}}}' \
        | curl_answer_at "$publish_packument_url" 200
}

# One more answer of the archive: 404, or 200 with the release's file or the text given.
archive_missing() {
    printf 'Not found' | curl_answer_at "$publish_archive_url" 404
}

archive_served() {
    if [ "$#" = 0 ]; then
        curl_answer_at "$publish_archive_url" 200 < "$archive"
    else
        printf '%s' "$1" | curl_answer_at "$publish_archive_url" 200
    fi
}

assert_packument_asked() {
    assert_call curl "$1" -sS --proto =https --retry 3 --max-time 30 -o "$step_temp/npm-files/packument.json" \
        -w '%{http_code}' "$publish_packument_url"
}

assert_archive_asked() {
    assert_call curl "$1" -sS --proto =https --proto-redir =https -L --max-time 60 \
        -o "$step_temp/npm-files/registry.tgz" -w '%{http_code}' "$publish_archive_url"
}

assert_published() {
    assert_status 0
    assert_line "@altnovatrail/canvas@0.1.9 is published: $integrity"
    assert_calls npm-isolated 1
    assert_call npm-isolated 1 publish "$archive" --access public --loglevel verbose
    # Trusted publishing: npm gets the OIDC variables, which the check before it keeps from it.
    assert_call_record npm-isolated 1 oidc "ACTIONS_ID_TOKEN_REQUEST_URL set" "ACTIONS_ID_TOKEN_REQUEST_TOKEN set"
}

test_publish_a_version_out_at_once_is_checked_in_one_round() {
    publish_step
    packument_with
    archive_served
    run_step
    assert_published
    assert_calls curl 2
    assert_packument_asked 1
    assert_archive_asked 2
    assert_calls sleep 0
    refute_has '::warning::'
}

test_publish_waits_in_rounds_for_the_packument_to_show_the_version() {
    publish_step
    packument_without
    packument_without
    packument_with
    archive_served
    run_step
    assert_published
    assert_line "round 1: @altnovatrail/canvas@0.1.9 is not in the registry yet"
    assert_line "round 2: @altnovatrail/canvas@0.1.9 is not in the registry yet"
    refute_has "round 3:"
    assert_calls curl 4
    assert_packument_asked 3
    assert_archive_asked 4
    assert_calls sleep 2
    assert_call sleep 1 10
    assert_call sleep 2 10
}

# The registry's race: the packument shows the version, and its archive answers 404 for a
# while. The packument is not asked again once it shows the version.
test_publish_waits_for_an_archive_the_registry_does_not_serve_yet() {
    publish_step
    packument_with
    archive_missing
    archive_missing
    archive_served
    run_step
    assert_published
    assert_line "round 1: the registry shows @altnovatrail/canvas@0.1.9, and does not serve its archive yet"
    assert_line "round 2: the registry shows @altnovatrail/canvas@0.1.9, and does not serve its archive yet"
    assert_calls curl 4
    assert_packument_asked 1
    assert_archive_asked 2
    assert_archive_asked 4
    assert_calls sleep 2
}

test_publish_a_registry_out_of_reach_for_a_round_is_asked_again() {
    publish_step
    : | curl_answer_at "$publish_packument_url" 000
    packument_with
    archive_served
    run_step
    assert_published
    assert_line "round 1: @altnovatrail/canvas@0.1.9 is not in the registry yet"
    assert_calls curl 3
    assert_calls sleep 1
}

test_publish_a_version_that_never_shows_fails_after_the_rounds() {
    publish_step
    packument_without
    run_step
    assert_status 1
    assert_line "round 120: @altnovatrail/canvas@0.1.9 is not in the registry yet"
    assert_line "::error::npm publish ended well, but @altnovatrail/canvas@0.1.9 is not in the registry after twenty minutes. The registry may be processing it still, past its delay at peak times: run the job again later, and the check of the npm package finds it by its integrity. Or it may be only staged, by a trusted publisher that allows npm stage publish alone, or npm/cli#9889: then approve or reject it on npmjs.com, let the trusted publisher publish, and run the job again."
    assert_calls curl 120
    assert_calls sleep 119
}

test_publish_an_archive_never_served_fails_after_the_rounds() {
    publish_step
    packument_with
    archive_missing
    run_step
    assert_status 1
    assert_line "round 120: the registry shows @altnovatrail/canvas@0.1.9, and does not serve its archive yet"
    assert_line "::error::The registry shows @altnovatrail/canvas@0.1.9, but did not serve its archive $publish_archive_url in twenty minutes. It may serve it later: run the job again later, and the check of the npm package finds the version by its integrity."
    assert_calls curl 121
    assert_packument_asked 1
    assert_calls sleep 119
}

test_publish_a_version_out_although_npm_failed_passes_with_a_warning() {
    publish_step
    stub_exit npm-isolated 1
    packument_without
    packument_with
    archive_served
    run_step
    assert_published
    assert_line "::warning::npm publish failed with 1, but the registry holds @altnovatrail/canvas@0.1.9, the release's file byte for byte."
    assert_calls sleep 1
}

test_publish_npm_failed_and_no_version_ends_after_three_rounds() {
    publish_step
    stub_exit npm-isolated 1
    packument_without
    run_step
    assert_status 1
    assert_line "round 3: @altnovatrail/canvas@0.1.9 is not in the registry yet"
    refute_has "round 4:"
    assert_line "::error::npm publish failed with 1, and @altnovatrail/canvas@0.1.9 is not in the registry; the lines above say why. The package's trusted publisher names the repository altnovatrail/canvas, the workflow release.yml, no environment, and allows npm publish."
    assert_calls curl 3
    assert_calls sleep 2
}

# Once the packument shows the version, its archive is waited for to the end, though npm failed.
test_publish_npm_failed_and_the_version_shown_waits_for_its_archive() {
    publish_step
    stub_exit npm-isolated 1
    packument_with
    archive_missing
    archive_missing
    archive_missing
    archive_missing
    archive_served
    run_step
    assert_published
    assert_line "round 4: the registry shows @altnovatrail/canvas@0.1.9, and does not serve its archive yet"
    assert_calls sleep 4
}

test_publish_another_integrity_stops_the_step_without_asking_the_archive() {
    publish_step
    packument_with sha512-another
    run_step
    assert_status 1
    assert_line "::error::@altnovatrail/canvas@0.1.9 is in the registry with the integrity sha512-another, and the release's file has $integrity."
    assert_calls curl 1
    assert_calls sleep 0
}

test_publish_an_archive_from_another_address_is_not_asked() {
    publish_step
    packument_with "$integrity" https://registry.example.invalid/canvas-0.1.9.tgz
    run_step
    assert_status 1
    assert_line '::error::The registry serves @altnovatrail/canvas@0.1.9 from "https://registry.example.invalid/canvas-0.1.9.tgz", not from https://registry.npmjs.org/.'
    assert_calls curl 1
}

test_publish_an_archive_that_is_not_the_releases_file_stops_the_step() {
    publish_step
    packument_with
    archive_served 'another archive'
    run_step
    assert_status 1
    assert_line "::error::The archive the registry serves for @altnovatrail/canvas@0.1.9 is not the release's file."
}

test_publish_a_version_npm_holds_already_publishes_nothing() {
    publish_step skip
    run_step
    assert_status 0
    assert_line "::notice::@altnovatrail/canvas@0.1.9 is in the npm registry already: nothing to publish."
    assert_calls npm-isolated 0
    assert_calls curl 0
}

test_publish_waits_twenty_minutes_in_a_job_that_has_the_time() {
    use_workflow release.yml
    assert_eq "$(wf_raw '.jobs.release["timeout-minutes"]')" 60 "timeout-minutes of the job release"
    # The stand-in cannot move SECONDS, so the cases end at the 120 rounds: the deadline and the
    # line that ends the rounds by it are held here as the step has them.
    local run
    run=$(wf_raw '.jobs.release.steps[] | select(.name == "Publish to npm") | .run')
    assert_eq "$(grep -cFx 'deadline=$((SECONDS + 1200))' <<< "$run")" 1 "the step's deadline"
    assert_eq "$(grep -cFx '    if [ "$round" = 120 ] || [ "$SECONDS" -ge "$deadline" ]; then break; fi' <<< "$run")" 1 "the end of the rounds"
}

test_publish_a_version_of_an_older_line_goes_out_with_its_tag() {
    publish_step publish previous
    packument_with
    archive_served
    run_step
    assert_status 0
    assert_line "@altnovatrail/canvas@0.1.9 is published with the tag previous: $integrity"
    assert_call npm-isolated 1 publish "$archive" --access public --tag previous --loglevel verbose
}

test_publish_a_version_without_provenance_passes_with_a_warning() {
    publish_step
    jq -n --arg i "$integrity" --arg t "$publish_archive_url" \
        '{name: "@altnovatrail/canvas", versions: {"0.1.9": {dist: {integrity: $i, tarball: $t}}}}' \
        | curl_answer_at "$publish_packument_url" 200
    archive_served
    run_step
    assert_published
    assert_line "::warning::@altnovatrail/canvas@0.1.9 has no provenance in the registry."
}

# The releases take no cache: the image of the job that signs is built from the
# Dockerfile, as the cache of the checks is not.
test_release_and_self_release_take_no_cache() {
    local file
    for file in release.yml self-release.yml; do
        use_workflow "$file"
        assert_eq "$(wf '[.. | objects | .uses? // empty | select(startswith("actions/cache"))] | length')" 0 "the steps of $file that use actions/cache"
    done
}

# The tests of "Sign every file" and "Verify the release". cosign and gh are the stand-ins;
# the certificate is made here by openssl, self-signed.

sign_identity=https://github.com/$shared_pin

# dist/ with a file of each name given, and nothing else.
dist_holding() {
    rm -rf "$step_temp/dist"
    mkdir -p "$step_temp/dist"
    local name
    for name in "$@"; do
        printf 'the bytes of %s\n' "$name" > "$step_temp/dist/$name"
    done
}

# The step for altnovatrail/canvas, of the workflow SIGN_WORKFLOW names, release.yml by default,
# whose dist/ holds the files given.
sign_step() {
    use_workflow "${SIGN_WORKFLOW:-release.yml}"
    select_step release 'name=Sign every file'
    runner_env GITHUB_REPOSITORY altnovatrail/canvas
    set_env TARGET "$target"
    ctx job.workflow_ref "$shared_pin"
    stub_in_temp cosign
    rm -rf "$step_temp/signatures"
    dist_holding "$@"
}

# A certificate for the bundles the stand-in writes, as Sigstore's bundle holds it.
sign_certificate() {
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$state/key.pem" \
        -subj /CN=a-stand-in-for-fulcio -days 1 -outform DER -out "$state/certificate.der" 2> /dev/null
    base64 -w0 "$state/certificate.der" > "$state/stub/cosign.cert"
}

# The index of cosign's call that does that for that file: sign_call sign-blob b.txt.
sign_call() {
    local call index=0
    local -a arguments
    while IFS= read -r call; do
        index=$((index + 1))
        mapfile -d '' -t arguments < "$call.argv"
        if [ "${arguments[0]}" = "$1" ] && [ "${arguments[-1]}" = "$2" ]; then
            echo "$index"
        fi
    done < <(harness_calls cosign)
}

# The first call: cosign initialize, into the cache the files' caches are copied from.
assert_initialized() {
    assert_call cosign 1 initialize
    assert_call_record cosign 1 tuf "$step_temp/signatures/tuf" cold
}

# Both calls of a file, as the step makes them, each with the file's own copy of the cache.
assert_signed() {
    local sign check
    sign=$(sign_call sign-blob "$1")
    check=$(sign_call verify-blob "$1")
    [ -n "$sign" ] && [ -n "$check" ] || fail "cosign did not both sign $1 and check it"
    [ "$sign" -lt "$check" ] || fail "cosign checked $1 before it signed it"
    assert_call cosign "$sign" sign-blob --yes --bundle "$1.sigstore.json" "$1"
    assert_call cosign "$check" verify-blob --bundle "$1.sigstore.json" \
        --certificate-identity "$sign_identity" \
        --certificate-oidc-issuer https://token.actions.githubusercontent.com \
        --certificate-github-workflow-repository altnovatrail/canvas \
        --certificate-github-workflow-sha "$target" \
        "$1"
    assert_call_record cosign "$sign" tuf "$step_temp/signatures/$1.tuf" warm
    assert_call_record cosign "$check" tuf "$step_temp/signatures/$1.tuf" warm
}

# The groups of the output, one a file, in the order given.
assert_groups_in_order() {
    local expected actual
    expected=$(printf '::group::%s\n' "$@")
    actual=$(grep '^::group::' "$state/run/output")
    assert_eq "$actual" "$expected" "the groups of the output"
}

sign_refusal() {
    printf '::error::%s: cosign did not sign it, or its signature did not verify; the group above holds what cosign said.' "$1"
}

test_sign_signs_and_checks_every_file_at_once_each_with_a_copy_of_one_tuf_cache() {
    sign_step a.txt b.txt c.txt
    sign_certificate
    # b waits for c's signature to begin, which it can only if the two run at once.
    echo "b.txt c.txt" > "$state/stub/cosign.waits"
    run_step
    assert_status 0
    assert_calls cosign 7
    assert_initialized
    assert_signed a.txt
    assert_signed b.txt
    assert_signed c.txt
    assert_groups_in_order a.txt b.txt c.txt
    assert_eq "$(grep -c '^Verified OK$' "$state/run/output")" 3 "the files checked"
    assert_line "        Subject: CN = a-stand-in-for-fulcio"
    refute_has "::error::"
    refute_has "::warning::"
}

test_sign_one_after_another_does_not_pass_the_stand_in_that_waits() {
    # The same wait, in a copy of the workflow with AT_ONCE 1: the signature of b waits in vain, so
    # the case above holds the files to run at once.
    "$YQ" '(.jobs.release.steps[] | select(.name == "Sign every file") | .env.AT_ONCE) = "1"' \
        "$HARNESS_ROOT/.github/workflows/release.yml" > "$state/one-at-a-time.yml"
    SIGN_WORKFLOW="$state/one-at-a-time.yml" sign_step a.txt b.txt c.txt
    echo "b.txt c.txt" > "$state/stub/cosign.waits"
    run_step
    assert_status 1
    assert_line "$(sign_refusal b.txt)"
    assert_line "cosign: the signature of b.txt waited in vain for that of c.txt"
    assert_signed a.txt
    assert_signed c.txt
}

test_sign_runs_eight_files_at_once() {
    use_workflow release.yml
    assert_eq "$(wf_raw '.jobs.release.steps[] | select(.name == "Sign every file") | .env.AT_ONCE')" 8 "AT_ONCE of Sign every file"
}

test_sign_a_trusted_root_cosign_cannot_fetch_signs_no_file() {
    sign_step a.txt b.txt
    : > "$state/stub/cosign.initialize-fails"
    run_step
    assert_status 1
    assert_line "Error: updating local metadata and targets: failed to download timestamp.json"
    assert_line "::error::cosign initialize could not fetch Sigstore's trusted root, so no file is signed; run the job again."
    assert_calls cosign 1
    assert_initialized
}

test_sign_a_file_cosign_cannot_sign_fails_the_step_by_its_name_once_every_file_has_run() {
    sign_step a.txt b.txt c.txt
    echo b.txt > "$state/stub/cosign.sign-fails"
    run_step
    assert_status 1
    assert_line "$(sign_refusal b.txt)"
    assert_eq "$(grep -c '^::error::' "$state/run/output")" 1 "the errors"
    assert_has "Error: signing b.txt: getting signer"
    assert_signed a.txt
    assert_signed c.txt
    assert_eq "$(sign_call verify-blob b.txt)" "" "the check of b.txt, which was not signed"
    assert_groups_in_order a.txt b.txt c.txt
}

test_sign_a_signature_that_does_not_verify_fails_the_step_by_its_name() {
    local name
    for name in a.txt c.txt; do
        sign_step a.txt b.txt c.txt
        echo "$name" > "$state/stub/cosign.verify-fails"
        run_step
        assert_status 1
        assert_line "$(sign_refusal "$name")"
        assert_eq "$(grep -c '^::error::' "$state/run/output")" 1 "the errors"
        assert_has "Error: none of the expected identities matched"
        assert_signed a.txt
        assert_signed b.txt
        assert_signed c.txt
    done
}

test_sign_a_single_file_is_signed_and_checked_once() {
    sign_step SHA256SUMS
    run_step
    assert_status 0
    assert_calls cosign 3
    assert_initialized
    assert_signed SHA256SUMS
    assert_line "::warning::The certificate of SHA256SUMS could not be printed; its bundle verified."
}

test_sign_a_file_xargs_never_ran_fails_the_step_by_its_name_and_xargs_by_its_status() {
    sign_step a.txt b.txt
    # xargs that runs nothing and fails by a status of its own: no file has its mark.
    printf '%s\n' '#!/usr/bin/env bash' 'cat > /dev/null' 'exit 125' > "$state/bin/xargs"
    chmod +x "$state/bin/xargs"
    run_step
    assert_status 1
    assert_line "cosign was not run for a.txt."
    assert_line "$(sign_refusal a.txt)"
    assert_line "$(sign_refusal b.txt)"
    assert_line "::error::xargs, which runs cosign for the files, ended with 125."
    assert_calls cosign 1
}

test_sign_xargs_that_fails_with_every_file_signed_fails_the_step_by_its_status() {
    sign_step a.txt
    # xargs that runs every call, then ends as a call killed by a signal would make it end.
    printf '%s\n' '#!/usr/bin/env bash' '/usr/bin/xargs "$@"' 'exit 125' > "$state/bin/xargs"
    chmod +x "$state/bin/xargs"
    run_step
    assert_status 1
    assert_signed a.txt
    refute_has "$(sign_refusal a.txt)"
    assert_line "::error::xargs, which runs cosign for the files, ended with 125."
}

# The step for altnovatrail/canvas, releasing v0.1.9 after v0.1.8, or after no release when the
# second argument is empty, with as many files in dist/ as the first says, f001 and on. The checkout
# is a repository of the case's own, its commit TARGET, and its origin a bare one beside it whose
# main is TARGET, or a newer commit with publish_tip_moves; spec's script in it writes down the
# release-refusal it is asked for, the error file's text too, and ends as
# RUNNER_TEMP/refusal.exit says, 1 by default: the tip of main is never let pass.
release_step() {
    local count=${1:-1} index
    use_workflow release.yml
    select_step release id=publish
    runner_env GITHUB_REPOSITORY altnovatrail/canvas
    ctx github.token a-stand-in-github-token
    ctx steps.version.outputs.version v0.1.9
    ctx steps.version.outputs.previous "${2-v0.1.8}"
    stub gh
    stub sleep
    rm -rf "$step_temp/dist"
    mkdir -p "$step_temp/dist"
    for ((index = 1; index <= count; index++)); do
        printf 'the bytes of f%03d\n' "$index" > "$step_temp/dist/$(printf 'f%03d' "$index")"
    done
    git -C "$step_workspace" init -q -b main
    git -C "$step_workspace" config user.email trial@example.invalid
    git -C "$step_workspace" config user.name trial
    mkdir -p "$step_workspace/spec/tools/toolchain"
    cat > "$step_workspace/spec/tools/toolchain/toolchain.sh" <<'SCRIPT'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$RUNNER_TEMP/refusal-call"
cat "$5" > "$RUNNER_TEMP/refusal-error"
exit "$(cat "$RUNNER_TEMP/refusal.exit" 2> /dev/null || echo 1)"
SCRIPT
    chmod 755 "$step_workspace/spec/tools/toolchain/toolchain.sh"
    git -C "$step_workspace" add -A
    git -C "$step_workspace" commit -q -m release
    release_target=$(git -C "$step_workspace" rev-parse HEAD)
    set_env TARGET "$release_target"
    git init -q --bare "$state/origin.git"
    git -C "$step_workspace" remote add origin "$state/origin.git"
    git -C "$step_workspace" push -q origin main
    release_tip=$release_target
}

publish_tip_moves() {
    git -C "$step_workspace" commit -q --allow-empty -m newer
    git -C "$step_workspace" push -q origin main
    release_tip=$(git -C "$step_workspace" rev-parse HEAD)
    git -C "$step_workspace" reset -q --hard "$release_target"
}

# The files f<first>…f<last> as the step names them, in dist/.
publish_files() {
    local index
    for ((index = $1; index <= $2; index++)); do
        printf '%s/dist/f%03d\n' "$step_temp" "$index"
    done
}

# The calls of gh up to the uploads: no draft left, the draft made, and found by its tag.
assert_draft_made() {
    local -a start=()
    if [ -n "${1-}" ]; then start=(--notes-start-tag "$1"); fi
    assert_call gh 1 release view v0.1.9 --repo altnovatrail/canvas --json databaseId,isDraft --jq 'select(.isDraft) | .databaseId'
    assert_call gh 2 release create v0.1.9 --repo altnovatrail/canvas --draft --target "$release_target" --title v0.1.9 --generate-notes "${start[@]}"
    assert_call gh 3 release view v0.1.9 --repo altnovatrail/canvas --json databaseId,isDraft --jq 'select(.isDraft) | .databaseId'
}

assert_uploaded() {
    local index=$1 first=$2 last=$3
    shift 3
    local -a files
    mapfile -t files < <(publish_files "$first" "$last")
    assert_call gh "$index" release upload v0.1.9 "${files[@]}" --repo altnovatrail/canvas "$@"
}

# What release <id> holds, its files by name and digest, a line each, against the files of dist/.
assert_release_holds() {
    local file expected=""
    for file in "$step_temp"/dist/*; do
        expected+="${file##*/}	sha256:$(sha256_of "$file")	uploaded"$'\n'
    done
    assert_eq "$(sort "$state/run/releases/$1.tsv")" "$(printf '%s' "$expected" | sort)" "what release $1 holds"
}

# The step's ending after a failure: the draft deleted, main fetched and spec's release-refusal
# asked about TARGET and the tip, with what the API answered.
assert_refusal_asked() {
    assert_eq "$(cat "$state/run/releases/drafts")" "" "the drafts left"
    assert_eq "$(cat "$step_temp/refusal-call")" "spec release-refusal $release_target $release_tip $step_temp/release-create.err" "the call of release-refusal"
    assert_eq "$(grep -Fc -- "$1" "$step_temp/refusal-error")" 1 "the errors release-refusal reads"
    refute_output published
}

test_publish_uploads_the_files_to_a_draft_in_rounds_a_minute_apart() {
    release_step 85
    run_step
    assert_status 0
    assert_calls gh 7
    assert_draft_made v0.1.8
    assert_uploaded 4 1 40
    assert_uploaded 5 41 80
    assert_uploaded 6 81 85
    assert_call gh 7 release edit v0.1.9 --repo altnovatrail/canvas --draft=false --latest
    assert_calls sleep 2
    assert_call sleep 1 60
    assert_call sleep 2 60
    assert_line "v0.1.9: 40 of 85 files uploaded to the draft."
    assert_line "v0.1.9: 85 of 85 files uploaded to the draft."
    assert_output published true
    assert_eq "$(cat "$state/run/releases/published")" 100 "the release published"
    assert_release_holds 100
    refute_has "::warning::"
}

test_publish_of_a_first_release_takes_the_notes_from_the_start() {
    release_step 1 ""
    run_step
    assert_status 0
    assert_draft_made
    assert_uploaded 4 1 1
    assert_calls sleep 0
    assert_output published true
}

test_publish_deletes_the_drafts_an_earlier_run_left_first() {
    release_step 2
    mkdir -p "$state/stub/releases"
    printf '%s\n' 7 8 > "$state/stub/releases/drafts"
    run_step
    assert_status 0
    assert_line "::warning::An earlier run left a draft of v0.1.9, 7; it is deleted."
    assert_line "::warning::An earlier run left a draft of v0.1.9, 8; it is deleted."
    assert_call gh 2 api --method DELETE repos/altnovatrail/canvas/releases/7
    assert_call gh 4 api --method DELETE repos/altnovatrail/canvas/releases/8
    assert_call gh 6 release create v0.1.9 --repo altnovatrail/canvas --draft --target "$release_target" --title v0.1.9 --generate-notes --notes-start-tag v0.1.8
    assert_output published true
    assert_eq "$(cat "$state/run/releases/published")" 100 "the release published"
    assert_release_holds 100
}

test_publish_a_draft_that_outlives_two_deletions_stops_before_a_draft_of_its_own() {
    release_step 1
    mkdir -p "$state/stub/releases"
    printf '%s\n' 7 8 9 > "$state/stub/releases/drafts"
    run_step
    assert_status 1
    assert_calls gh 5
    assert_line "A draft of v0.1.9, 9, is still there after two deletions."
    assert_eq "$(cat "$step_temp/refusal-call")" "spec release-refusal $release_target $release_tip $step_temp/release-create.err" "the call of release-refusal"
    refute_output published
}

test_publish_tries_a_round_the_secondary_limit_refused_again_with_the_files_it_lacks() {
    release_step 50
    printf '%s\n' ok 'limit 3' > "$state/stub/gh-upload.answers"
    run_step
    assert_status 0
    assert_uploaded 4 1 40
    assert_uploaded 5 41 50
    assert_line "GitHub's secondary rate limit refused the upload; it is tried again in 120 s."
    assert_call gh 6 release view v0.1.9 --repo altnovatrail/canvas --json assets --jq '.assets[] | select(.state == "uploaded") | .digest'
    # f044 is half uploaded, by its name alone: it goes again, over the name.
    assert_uploaded 7 44 50 --clobber
    assert_call gh 8 release edit v0.1.9 --repo altnovatrail/canvas --draft=false --latest
    assert_calls sleep 2
    assert_call sleep 1 60
    assert_call sleep 2 120
    assert_output published true
    assert_release_holds 100
}

test_publish_a_round_that_went_through_all_the_same_is_not_uploaded_again() {
    release_step 3
    # The secondary limit after all three files: the draft holds them, and nothing is uploaded again.
    printf '%s\n' 'limit 3' > "$state/stub/gh-upload.answers"
    run_step
    assert_status 0
    assert_calls gh 6
    assert_call gh 6 release edit v0.1.9 --repo altnovatrail/canvas --draft=false --latest
    assert_output published true
    assert_release_holds 100
}

test_publish_gives_up_on_the_secondary_limit_after_three_tries_more() {
    release_step 2
    printf '%s\n' 'limit 0' 'limit 0' 'limit 0' 'limit 0' > "$state/stub/gh-upload.answers"
    run_step
    assert_status 1
    assert_calls sleep 3
    assert_call sleep 1 120
    assert_call sleep 2 240
    assert_call sleep 3 480
    assert_line "The draft of v0.1.9, 100, is deleted."
    assert_refusal_asked "HTTP 403: You have exceeded a secondary rate limit."
    refute_has "release edit"
}

test_publish_another_refusal_of_an_upload_is_not_tried_again() {
    release_step 2
    printf '%s\n' 'fail 1' > "$state/stub/gh-upload.answers"
    run_step
    assert_status 1
    assert_calls sleep 0
    assert_line "The draft of v0.1.9, 100, is deleted."
    assert_refusal_asked "HTTP 422: Validation Failed"
}

test_publish_a_refusal_release_refusal_lets_pass_ends_the_step_well() {
    release_step 2
    publish_tip_moves
    echo "HTTP 403: Resource not accessible by integration (https://docs.github.com/rest/releases/releases#update-a-release)" > "$state/stub/gh-edit.err"
    echo 0 > "$step_temp/refusal.exit"
    run_step
    assert_status 0
    assert_line "The draft of v0.1.9, 100, is deleted."
    assert_line "::warning::${release_target} is no longer the tip of main (${release_tip}) and adds or modifies its workflow files, and the Releases API refused it; the release of the tip covers it."
    assert_refusal_asked "HTTP 403: Resource not accessible by integration"
}

test_publish_a_failed_create_leaves_no_draft_to_delete() {
    release_step 1
    echo "HTTP 404: Not Found" > "$state/stub/gh-create.err"
    run_step
    assert_status 1
    assert_calls gh 2
    refute_has "is deleted"
    assert_refusal_asked "HTTP 404: Not Found"
}

test_publish_a_create_that_makes_no_draft_gh_finds_stops_the_step() {
    release_step 1
    : > "$state/stub/gh-create.nodraft"
    run_step
    assert_status 1
    assert_calls gh 3
    assert_refusal_asked "gh release create made no draft of v0.1.9 that gh release view finds."
}

test_publish_a_draft_it_cannot_delete_is_named() {
    release_step 1
    printf '%s\n' 'fail 0' > "$state/stub/gh-upload.answers"
    echo 1 > "$state/stub/gh-delete.exit"
    run_step
    assert_status 1
    assert_line "::warning::The draft of v0.1.9, 100, could not be deleted; the next run of this release deletes it."
    assert_eq "$(cat "$state/run/releases/drafts")" 100 "the drafts left"
    refute_output published
}

test_publish_a_release_published_though_gh_failed_is_left_to_the_run_again() {
    release_step 1
    : > "$state/stub/gh-edit.lost"
    run_step
    assert_status 1
    assert_line "::warning::v0.1.9 is published all the same, 100: a run again verifies it."
    assert_eq "$(cat "$state/run/releases/published")" 100 "the release published"
    refute_output published
}

# The step for altnovatrail/canvas, after v0.1.9 came out with the files given in dist/.
verify_step() {
    use_workflow release.yml
    select_step release 'name=Verify the release'
    runner_env GITHUB_REPOSITORY altnovatrail/canvas
    set_env TARGET "$target"
    set_env VERSION v0.1.9
    ctx github.token a-stand-in-github-token
    stub gh
    stub sleep
    dist_holding "$@"
}

# The attestation gh release verify --format json prints, as for a release of altnovatrail's: the
# tag's commit first, by its sha1 and no name, then every file the folder given holds, by its name
# and sha256.
verify_attestation() {
    local file
    for file in "$1"/*; do
        jq -n --arg name "${file##*/}" --arg digest "$(sha256_of "$file")" \
            '{name: $name, digest: {sha256: $digest}}'
    done | jq -s --arg target "$target" \
        '{attestation: {bundle: {}}, verificationResult: {statement: {subject: ([{uri: "pkg:github/altnovatrail/canvas@v0.1.9", digest: {sha1: $target}}] + .)}}}' \
        > "$state/stub/gh-verify.json"
}

sha256_of() {
    sha256sum < "$1" | cut -d' ' -f1
}

verify_refusal() {
    printf '::error::The attestation of v0.1.9 names no file with sha256:%s, the bytes of %s here: the release holds other bytes, or none.' "$(sha256_of "$step_temp/dist/$1")" "$1"
}

test_verify_holds_every_file_to_the_attestation_in_one_call() {
    verify_step SHA256SUMS altnovatrail-canvas-0.1.9.tgz altnovatrail-canvas-0.1.9.tgz.sigstore.json
    verify_attestation "$step_temp/dist"
    run_step
    assert_status 0
    assert_calls gh 1
    assert_call gh 1 release verify v0.1.9 --repo altnovatrail/canvas --format json
    assert_calls sleep 0
    assert_line "v0.1.9: its attestation verifies."
    local name
    for name in SHA256SUMS altnovatrail-canvas-0.1.9.tgz altnovatrail-canvas-0.1.9.tgz.sigstore.json; do
        assert_line "${name}: sha256:$(sha256_of "$step_temp/dist/$name"), which the attestation of v0.1.9 names."
    done
    refute_has "::error::"
}

test_verify_a_file_whose_bytes_the_release_does_not_hold_fails_the_step_by_its_name() {
    verify_step a.txt b.txt c.txt
    verify_attestation "$step_temp/dist"
    echo "more" >> "$step_temp/dist/b.txt"
    printf 'the bytes of %s\n' d.txt > "$step_temp/dist/d.txt"
    run_step
    assert_status 1
    assert_line "$(verify_refusal b.txt)"
    assert_line "$(verify_refusal d.txt)"
    assert_eq "$(grep -c '^::error::' "$state/run/output")" 2 "the errors"
    assert_has "a.txt: sha256:"
    assert_has "c.txt: sha256:"
}

test_verify_a_file_github_renamed_holds_by_its_bytes() {
    # GitHub renames a file with special characters on upload: the subject has the new name, and
    # the file here its old one.
    verify_step pkg-1.0.0+build.tgz
    verify_attestation "$step_temp/dist"
    jq '.verificationResult.statement.subject[1].name = "pkg-1.0.0.build.tgz"' "$state/stub/gh-verify.json" > "$state/renamed.json"
    mv "$state/renamed.json" "$state/stub/gh-verify.json"
    run_step
    assert_status 0
    assert_line "pkg-1.0.0+build.tgz: sha256:$(sha256_of "$step_temp/dist/pkg-1.0.0+build.tgz"), which the attestation of v0.1.9 names."
}

test_verify_an_attestation_that_names_no_file_by_its_sha256_fails_the_step() {
    local attestation
    for attestation in \
        '{"verificationResult": {"statement": {"subject": [{"uri": "pkg:github/altnovatrail/canvas@v0.1.9", "digest": {"sha1": "0123"}}]}}}' \
        '{"verificationResult": {"statement": {"subject": [{"name": "a.txt", "digest": {"sha512": "0123"}}]}}}' \
        '{"attestation": {}}' \
        'not json'; do
        verify_step a.txt
        printf '%s\n' "$attestation" > "$state/stub/gh-verify.json"
        run_step
        assert_status 1
        assert_line "::error::The attestation of v0.1.9 that gh release verify printed names no file by its sha256, so no file of the release could be checked against it."
        refute_has "a.txt: sha256:"
    done
}

test_verify_waits_for_the_attestation_five_times_ten_seconds() {
    verify_step a.txt
    verify_attestation "$step_temp/dist"
    echo 2 > "$state/stub/gh-verify.fails"
    run_step
    assert_status 0
    assert_calls gh 3
    assert_calls sleep 2
    assert_call sleep 1 10
    assert_line "attempt 2: not verified yet"
    assert_has "a.txt: sha256:"

    verify_step a.txt
    verify_attestation "$step_temp/dist"
    echo 5 > "$state/stub/gh-verify.fails"
    run_step
    assert_status 1
    assert_calls gh 5
    assert_calls sleep 4
    assert_line "::error::v0.1.9 is published, but its attestation does not verify."
    refute_has "a.txt: sha256:"
}

test_verify_without_files_here_verifies_the_release_alone() {
    verify_step
    rmdir "$step_temp/dist"
    echo '{}' > "$state/stub/gh-verify.json"
    run_step
    assert_status 0
    assert_calls gh 1
    assert_line "v0.1.9: its attestation verifies."
}
