import Foundation

/// The scripts that run inside macOS VMs. macOS ships bash 3.2, so nothing newer.
public enum MacProvisionScript {
    /// The user jobs run as: an administrator with passwordless `sudo`, like on GitHub-hosted
    /// runners, logged in automatically so that simulators and UI tests have a session.
    public static let user = "runner"
    /// Homerun's own files in the image, owned by root.
    public static let homerunFolder = "/usr/local/homerun"
    public static let guestAgentName = "homerun-guest"

    /// Starts the one-job runner as ``user``. Sent by the host at every job (``GuestMessage``), so a
    /// change here needs no image rebuild. JITCONFIG is in this process's environment only and unset
    /// before the runner starts, so the job's own steps never see it there.
    public static let entrypoint = #"""
        #!/bin/bash
        set -euo pipefail
        : "${JITCONFIG:?JITCONFIG is not set}"
        cfg="$JITCONFIG"
        unset JITCONFIG
        export PATH=/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
        export LANG=en_US.UTF-8
        cd "$HOME/actions-runner"
        sudo mkdir -p /usr/local/bin
        sudo tee /usr/local/bin/docker >/dev/null <<'HOMERUN_DOCKER'
        \#(ProvisionScript.dockerShim)HOMERUN_DOCKER
        sudo chmod 0755 /usr/local/bin/docker
        hook=/tmp/homerun-job-started.sh
        cat > "$hook" <<'HOMERUN_HOOK'
        \#(ProvisionScript.jobStartedHook)HOMERUN_HOOK
        chmod 0755 "$hook"
        export ACTIONS_RUNNER_HOOK_JOB_STARTED="$hook"
        runner=$$
        (
            while [ ! -s /tmp/homerun-job ] && kill -0 "$runner" 2>/dev/null; do sleep 1; done
            if [ -s /tmp/homerun-job ]; then cat /tmp/homerun-job; fi
        ) &
        ./run.sh --jitconfig "$cfg" &
        pid=$!
        trap 'kill -TERM "$pid" 2>/dev/null || true' TERM INT
        status=0
        wait "$pid" || status=$?
        while kill -0 "$pid" 2>/dev/null; do
            status=0
            wait "$pid" || status=$?
        done
        exit "$status"

        """#
}
