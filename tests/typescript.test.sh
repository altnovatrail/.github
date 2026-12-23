# shellcheck shell=bash disable=SC2016 # jq's variables and GitHub's expressions stay unexpanded in single quotes.
# The tests of typescript.yml. Its steps that are go.yml's, the toolchain image and the upload
# of the coverage, run in go.yml's cases, and the cases here hold the two files alike. The
# checkout, which takes the spec submodule for the licenses job alone, is an action, and the
# harness runs no action: its input is read as text.
# shellcheck source=tests/lib.sh
. "${BASH_SOURCE[0]%/*}/lib.sh"

# The checks of the matrix, one a line, with the input engines or without it, and with the names of
# the input checks, a JSON list, after the shared ones. The harness evaluates no expression: its
# text is held whole, and what it gives is worked out here.
typescript_checks() {
    local engines="" further
    assert_eq "$(wf_raw '.jobs.check.strategy.matrix.check')" \
        "\${{ fromJSON(format('[\"lint\", \"test\"{0}, \"vuln\", \"licenses\"{1}]', inputs.engines && ', \"engines\"' || '', join(fromJSON(inputs.checks), '') != '' && format(', \"{0}\"', join(fromJSON(inputs.checks), '\", \"')) || '')) }}" "the matrix of check"
    case $1 in
        with) engines=', "engines"' ;;
        without) ;;
        *) harness_refuse "typescript_checks takes with or without, not $1" ;;
    esac
    further=$(jq -r 'if length > 0 then ", \"" + join("\", \"") + "\"" else "" end' <<< "${2:-[]}")
    jq -r '.[]' <<< "[\"lint\", \"test\"$engines, \"vuln\", \"licenses\"$further]"
}

test_typescript_is_called_with_the_inputs_engines_and_checks_alone_no_secrets_and_gives_the_token_to_the_coverage_job_alone() {
    use_workflow typescript.yml
    assert_eq "$(wf '.on.workflow_call | keys')" '["inputs"]' "on"
    assert_eq "$(wf '.on.workflow_call.inputs | map_values({type, default})')" '{"engines":{"type":"boolean","default":false},"checks":{"type":"string","default":"[]"}}' "the inputs"
    assert_eq "$(wf '.permissions')" '{"contents":"read"}' "the workflow's permissions"
    assert_eq "$(wf '.jobs | keys')" '["check","coverage","toolchain"]' "the jobs"
    assert_eq "$(wf '[.jobs | to_entries[] | select(.value | has("permissions")) | .key]')" '["coverage"]' "the jobs with permissions of their own"
    assert_eq "$(wf '.jobs.coverage.permissions')" '{"contents":"read","id-token":"write"}' "the coverage job's permissions"
}

test_typescript_hands_its_lcov_report_on_by_an_artifact_of_its_own() {
    use_workflow typescript.yml
    assert_eq "$(wf '.jobs.check.steps[-1].with')" \
        '{"name":"typescript-coverage","path":"coverage/lcov.info","retention-days":7,"if-no-files-found":"error"}' "the inputs of the step that uploads the report"
    assert_eq "$(wf '.jobs.coverage.steps[1].with.name')" '"typescript-coverage"' "the artifact the coverage job downloads"
    assert_eq "$(wf '.jobs.coverage.steps[3].with.files')" '"coverage/lcov.info"' "the report it uploads"
}

test_typescript_uploads_its_coverage_as_go_does_but_for_its_artifact_and_report() {
    local go="$state/go.json" typescript
    use_workflow go.yml
    # go.yml saves its Go caches after the report, which typescript.yml has none of.
    wf '{report: [.jobs.check.steps[] | select(.name == "ci-${{ matrix.check }}" or .name == "Coverage report")], coverage: .jobs.coverage}' > "$go"
    use_workflow typescript.yml
    # The ci- step differs by --init and --ipc, which cases of their own hold; here only its name
    # stands, so that the report comes right after it in both.
    typescript=$(wf '{report: (.jobs.check.steps[-2:] | .[0] |= {name}), coverage: .jobs.coverage} | tojson
        | gsub("typescript-coverage"; "go-coverage") | gsub("coverage/lcov\\.info"; "coverage/go.out") | fromjson')
    assert_eq "$typescript" "$(jq -c '.report[0] |= {name}' "$go")" "the upload of typescript.yml, read as go.yml's"
}

test_typescript_runs_each_check_as_a_job_named_after_it() {
    use_workflow typescript.yml
    assert_eq "$(wf '.jobs.check.strategy | del(.matrix.check)')" '{"fail-fast":false,"matrix":{}}' "the strategy"
    assert_eq "$(wf '.jobs.check.name')" '"${{ matrix.check }}"' "the job's name"
}

# Without the input the callers' rulesets name the four checks they named before; with it
# "TypeScript / engines" comes beside "TypeScript / test", and nothing else changes.
test_typescript_runs_the_check_engines_with_the_input_alone() {
    use_workflow typescript.yml
    assert_eq "$(typescript_checks without)" $'lint\ntest\nvuln\nlicenses' "the checks without engines"
    assert_eq "$(typescript_checks with)" $'lint\ntest\nengines\nvuln\nlicenses' "the checks with engines"
}

# The names of the input checks come after the shared ones, as jobs of the same matrix.
test_typescript_runs_the_callers_further_checks_after_the_shared_ones() {
    use_workflow typescript.yml
    assert_eq "$(typescript_checks with '["lessons","webkit-lessons"]')" $'lint\ntest\nengines\nvuln\nlicenses\nlessons\nwebkit-lessons' "the checks with engines and two more"
    assert_eq "$(typescript_checks without '["lessons"]')" $'lint\ntest\nvuln\nlicenses\nlessons' "the checks with one more"
}

# A further check runs in the stage toolchain, where the browsers are, whatever the core; a name no
# recipe of a check has stops its job.
test_typescript_runs_a_further_check_in_the_stage_toolchain_and_refuses_a_name_no_recipe_has() {
    local check
    use_workflow typescript.yml
    for check in lessons webkit-lessons vectors-2; do
        select_step check 'name=Name of the check'
        ctx matrix.check "$check"
        run_step
        assert_status 0
        select_step check 'name=Toolchain stage'
        ctx matrix.check "$check"
        ctx needs.toolchain.outputs.core toolchain-core
        run_step
        assert_status 0
        assert_output stage toolchain
    done
    for check in "" Lessons "a b" -lessons lessons- 'a$b' "a;b"; do
        select_step check 'name=Name of the check'
        ctx matrix.check "$check"
        run_step
        assert_status 1
        assert_line "::error::The input checks names \"${check}\", not a word of small letters, digits and -, as a recipe ci-<name> has it."
    done
}

test_typescript_checks_the_submodule_out_for_the_licenses_job_alone() {
    use_workflow typescript.yml
    assert_eq "$(wf '.jobs.check.steps[0].with')" \
        '{"submodules":"${{ matrix.check == '"'licenses'"' }}","persist-credentials":false}' "the checkout's inputs"
}

# The stages, their cache and the job toolchain are go.yml's, step for step, but for the names of
# the artifacts: the cases of go.yml run them, and the tests there hold the jobs of both files to the
# same steps.
test_typescript_builds_the_toolchain_stage_and_caches_it_as_go_does() {
    local go typescript
    use_workflow go.yml
    go=$(wf '{toolchain: .jobs.toolchain, check: (.jobs.check.steps | (map(.name) | index("Toolchain image")) as $i | .[$i - 3:$i + 1])}')
    use_workflow typescript.yml
    typescript=$(wf '{toolchain: .jobs.toolchain, check: (.jobs.check.steps | (map(.name) | index("Toolchain image")) as $i | .[$i - 3:$i + 1])}
        | (.toolchain.steps[] | select(.uses // "" | startswith("actions/upload-artifact@")) | .with.name) |= sub("^typescript-"; "go-")')
    assert_eq "$typescript" "$go" "the toolchain stage, its cache and the job toolchain"
}

test_typescript_runs_each_recipe_with_ci_and_those_with_browsers_alone_with_the_hosts_ipc() {
    use_workflow typescript.yml
    local checks check
    local -a ipc
    checks=$(typescript_checks with '["lessons"]')
    select_step check 'name=ci-${{ matrix.check }}'
    stub docker
    runner_env STRAY_TOKEN "a variable of the runner's the step does not name"
    for check in $checks; do
        ipc=()
        case $check in test | engines | lessons) ipc=(--ipc=host) ;; esac
        ctx matrix.check "$check"
        run_step
        assert_status 0
        assert_calls docker 1
        assert_call docker 1 run --rm --init "${ipc[@]}" --user "$(id -u):$(id -g)" --env HOME=/tmp --env CI \
            --volume "$step_workspace:/work" --workdir /work novatrail-toolchain just "ci-$check"
        assert_call_record docker 1 env CI=true
    done
}

test_typescript_fails_the_check_with_the_recipe() {
    use_workflow typescript.yml
    select_step check 'name=ci-${{ matrix.check }}'
    ctx matrix.check lint
    stub docker
    stub_exit docker 1
    run_step
    assert_status 1
}
