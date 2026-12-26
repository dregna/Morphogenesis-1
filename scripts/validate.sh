#!/usr/bin/env bash
# Runs all automated checks:
#
#   docs   links between documents lead somewhere, and tests named in docs/PROJECT.md exist
#   build  the tests, the tool and the application
#   tests  every target in Tests/, two at a time where they do not disturb each other
#   app    the application tries itself in a window, with lives of its own
#
#   scripts/validate.sh                 all of it; about half an hour, most of it tests
#   scripts/validate.sh docs build      only these
#   VALIDATE_JOBS=1 scripts/validate.sh one after another
#
# `app` opens a window for some minutes and needs a display that is on: with a sleeping one it may report a fault or be incomplete.
# Ends with 0 if all is well and 1 if not. The output of each part is in .build/validate.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

jobs_at_once="${VALIDATE_JOBS:-2}"
[[ "$jobs_at_once" =~ ^[1-9][0-9]*$ ]] || { echo "VALIDATE_JOBS has to be a number from 1 on" >&2; exit 2; }
steps=("$@")
[[ ${#steps[@]} -gt 0 ]] || steps=(docs build tests app)
for step in "${steps[@]}"; do
    case "$step" in
        docs|build|tests|app) ;;
        *) echo "usage: scripts/validate.sh [docs] [build] [tests] [app]" >&2; exit 2 ;;
    esac
done

logs="$PWD/.build/validate"
mkdir -p "$logs"
work="$(mktemp -d "${TMPDIR:-/tmp}/morphogenesis-validate.XXXXXX")"
failed=()
running=()

# Ends what this script has started, and with it what that has started.
end_tree() {
    local child
    for child in $(pgrep -P "$1"); do end_tree "$child"; done
    kill "$1" 2>/dev/null
}
clean_up() {
    local pid
    for pid in ${running[@]+"${running[@]}"}; do end_tree "$pid"; done
    rm -rf "$work"
}
trap clean_up EXIT
trap 'exit 130' INT TERM

wants() {
    local step
    for step in "${steps[@]}"; do [[ "$step" == "$1" ]] && return 0; done
    return 1
}

# report NAME STATUS SECONDS [WORDS]
report() {
    if [[ "$2" == 0 ]]; then
        printf 'ok      %-20s %5s s  %s\n' "$1" "$3" "${4:-}"
    else
        printf 'FAILED  %-20s %5s s  %s\n' "$1" "$3" "${4:-}"
        echo "        see $logs/$1.log"
        failed+=("$1")
    fi
}

# run NAME COMMAND...
run() {
    local name="$1" start=$SECONDS status=0
    shift
    "$@" >"$logs/$name.log" 2>&1 &
    running=($!)
    wait "${running[0]}" || status=$?
    running=()
    report "$name" "$status" $((SECONDS - start))
    return "$status"
}

# MARK: Documents

check_docs() {
    local status=0 file link target name
    while IFS= read -r file; do
        while IFS= read -r link; do
            case "$link" in http:*|https:*|mailto:*|\#*|"") continue ;; esac
            target="${link%%#*}"
            [[ -e "$(dirname "$file")/$target" ]] || { echo "$file: $link leads nowhere"; status=1; }
        done < <(grep -oE '\]\([^) ]+\)' "$file" | sed -E 's/^\]\(//; s/\)$//')
        grep -Hn 'TO FILL' "$file"
    done < <(git ls-files --cached --others --exclude-standard -- README.md 'docs/*.md')
    # In the tables, what stands in backticks and begins with a small letter is a test.
    while IFS= read -r name; do
        grep -rqE "func \`?$name\`?[(<]" Tests || { echo "docs/PROJECT.md: there is no test $name"; status=1; }
    done < <(sed -n '/^## What verifies what/,$p' docs/PROJECT.md | grep -oE '`[a-z][A-Za-z0-9]+`' | tr -d '`' | sort -u)
    return "$status"
}

# MARK: Tests

# Several may run at one time: nothing is built any more, so none needs the lock on the products.
begin_tests() {
    scripts/test.sh --skip-build --ignore-lock --filter "^$1\\." >"$logs/$1.log" 2>&1
}

# A run without any test is no success, whatever its status.
judge_tests() {
    local name="$1" status="$2" words
    words="$(grep -oE 'Test run with [0-9]+ tests? in [0-9]+ suites? (passed|failed).*' "$logs/$name.log" | tail -1)"
    if [[ ! "$words" =~ ^Test\ run\ with\ [1-9][0-9]*\ tests?\ .*passed ]]; then
        [[ "$status" == 0 ]] && status=1
        words="${words:-no test was run to its end}"
    fi
    report "$name" "$status" "$3" "$words"
}

# run_together NAME...
run_together() {
    local start=$SECONDS name status index names=("$@") pids=()
    for name in "${names[@]}"; do
        begin_tests "$name" &
        pids+=($!)
        running=("${pids[@]}")
    done
    for index in "${!names[@]}"; do
        status=0
        wait "${pids[$index]}" || status=$?
        # With several, those that end sooner are told when their turn has come, with the time until then.
        judge_tests "${names[$index]}" "$status" $((SECONDS - start))
    done
    running=()
}

run_tests() {
    local folder name alone=() together=() batch=()
    for folder in Tests/*Tests; do
        name="$(basename "$folder")"
        case "$name" in
            # Growth uses the processor and drawing the GPU, so they go well beside each other.
            MorphoCoreTests|RenderTests) together+=("$name") ;;
            # The others watch the clock, or are new and unknown here.
            *) alone+=("$name") ;;
        esac
    done
    for name in ${together[@]+"${together[@]}"}; do
        batch+=("$name")
        if [[ ${#batch[@]} -ge $jobs_at_once ]]; then
            run_together "${batch[@]}"
            batch=()
        fi
    done
    [[ ${#batch[@]} -eq 0 ]] || run_together "${batch[@]}"
    for name in ${alone[@]+"${alone[@]}"}; do run_together "$name"; done
}

# MARK: The application

try_app() {
    local app="$work/Morphogenesis.app/Contents/MacOS/Morphogenesis"
    if [[ ! -x "$app" ]]; then
        run app-build scripts/build-app.sh "$work" || return
    fi
    # Away from the lives of whoever runs this.
    run app "$app" --windowed --size 960x540 --seed 1 --folder "$work/lives" --output "$logs/app" --autotest 20
}

# MARK: All of it

echo "Checking: ${steps[*]}. Logs: $logs"
if wants docs; then
    run docs check_docs
    grep 'TO FILL' "$logs/docs.log" | sed 's/^/        /'
fi

built=yes
if wants build || wants tests; then
    # One after another, as each takes all of the processor. The tests are built by running the smallest of their suites.
    run build-tests scripts/test.sh --filter '^MorphoCoreTests\.ConstantsTests' || built=no
fi
if wants build; then
    run build-tool swift build -c release --product morpho-tool
    run app-build scripts/build-app.sh "$work"
fi
if wants tests; then
    if [[ "$built" == yes ]]; then run_tests; else echo "        The tests could not be built, so they were not run."; fi
fi
wants app && try_app

echo
if [[ ${#failed[@]} -eq 0 ]]; then
    echo "All is well."
else
    echo "FAILED: ${failed[*]}"
    exit 1
fi
