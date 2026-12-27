import Foundation
import Testing
@testable import HomerunCore

@Suite struct WorkflowCheckTests {
    @Test func findsContainerAndServicesJobsThatRunOnHomerun() {
        let yaml = """
            name: CI
            on: [push]
            jobs:
              lint:
                runs-on: ubuntu-latest
                container: swift:6.2      # GitHub-hosted: fine
              test:
                runs-on: [self-hosted, homerun]
                services:
                  postgres:
                    image: postgres:16
                steps:
                  - run: swift test
              "build":
                runs-on:
                  - self-hosted
                  - homerun-swift
                container:
                  image: swift:6.2
                services:
                  redis:
                    image: redis
              routed:
                needs: route
                runs-on: ${{ fromJSON(needs.route.outputs.runs-on) }}
                container: node:22
              plain:
                runs-on: [self-hosted, homerun]
                steps:
                  - name: "container: in a step name is not a key"
                    run: echo services
            """
        let findings = WorkflowCheck.unsupportedJobs(in: yaml)
        #expect(findings == [
            .init(job: "test", keys: ["services"], runsOn: .homerun),
            .init(job: "build", keys: ["container", "services"], runsOn: .homerun),
            .init(job: "routed", keys: ["container"], runsOn: .maybe),
        ])
        #expect(findings[1].message.contains("container: and services:"))
    }

    @Test func theRoutingVariableCountsAsHomerun() {
        let yaml = """
            jobs:
              a:
                runs-on: ${{ vars.HOMERUN_RUNNER || 'ubuntu-24.04' }}
                container: x
            """
        #expect(WorkflowCheck.unsupportedJobs(in: yaml).map(\.runsOn) == [.homerun])
        #expect(WorkflowCheck.unsupportedJobs(in: "name: x\non: push\n").isEmpty)
    }

    // MARK: The whole check

    let served = WorkflowCheck.Context(configuration: PoolConfiguration(
        scope: .repositories(["vdk/app"]), environments: [RunnerEnvironment(name: "default", rootfs: "/i")]))

    func severities(_ yaml: String, _ context: WorkflowCheck.Context) -> [WorkflowCheck.Problem.Severity] {
        WorkflowCheck.problems(in: yaml, context: context).map(\.severity)
    }

    @Test func labelsNoRunnerHasAreFoundInEveryWayToWriteThem() {
        for runsOn in ["[self-hosted, homerun-gpu]", "homerun-gpu", "\"homerun-gpu\"", "[self-hosted, homerun, X64]",
                       "\n      - self-hosted\n      - homerun-gpu", "\n    - self-hosted\n    - homerun-gpu",
                       "\n      group: mini\n      labels: [self-hosted, homerun-gpu]"] {
            let yaml = "jobs:\n  a:\n    runs-on: \(runsOn)\n    steps: []\n"
            #expect(severities(yaml, served) == [.warning, .note], "\(runsOn)")
            // Nothing known about this Mac: nothing to say about its labels.
            #expect(severities(yaml, WorkflowCheck.Context()) == [.note], "\(runsOn)")
        }
        #expect(severities("jobs:\n  a:\n    runs-on: [Self-Hosted, homerun, linux]\n", served) == [.note])
        #expect(severities("jobs:\n  a:\n    runs-on: ubuntu-latest\n  b:\n    runs-on: [self-hosted, gpu]\n", served).isEmpty)
    }

    @Test func aMissingFallbackIsANoteAndRoutingMustBeTurnedOn() {
        let variable = "jobs:\n  a:\n    runs-on: ${{ vars.HOMERUN_RUNNER || 'ubuntu-24.04' }}\n"
        let route = """
            jobs:
              route:
                runs-on: ubuntu-latest
                steps:
                  - uses: NVMNovem/homerun-route@1
              a:
                needs: route
                runs-on: ${{ fromJSON(needs.route.outputs.runs-on) }}
            """
        #expect(severities(variable, served) == [.warning])
        #expect(severities(route, served) == [.warning])
        #expect(severities("jobs:\n  a:\n    runs-on: ${{ vars.HOMERUN_RUNNER }}\n", WorkflowCheck.Context()) == [.warning])
        var on = PoolConfiguration(scope: .repositories(["vdk/app"]), environments: [RunnerEnvironment(name: "default", rootfs: "/i")])
        on.fallbackVariable = FallbackVariable()
        on.heartbeatVariable = HeartbeatVariable()
        #expect(severities(variable, .init(configuration: on)).isEmpty)
        #expect(severities(route, .init(configuration: on)).isEmpty)
    }

    @Test func aPublicRepositoryIsAnErrorOnlyWhenJobsGoToHomerun() {
        let isPublic = WorkflowCheck.Context(repositoryIsPublic: true)
        #expect(severities("jobs:\n  a:\n    runs-on: [self-hosted, homerun]\n", isPublic) == [.error, .note])
        #expect(severities("jobs:\n  a:\n    runs-on: ubuntu-latest\n", isPublic).isEmpty)
        #expect(severities("jobs:\r\n  a:\r\n    runs-on: homerun\r\n    container: x\r\n", WorkflowCheck.Context()) == [.error, .note])
    }

    @Test func containerRuntimesAreRefusedAsPackages() {
        #expect(EnvironmentRecipe(aptPackages: ["docker.io"]).problem?.contains("container runtime") == true)
        #expect(EnvironmentRecipe(aptPackages: ["podman"]).problem != nil)
        #expect(EnvironmentRecipe(aptPackages: ["postgresql", "redis-server"]).problem == nil)
    }
}

extension ProcessTests {
@Suite struct DockerShimTests {
    @Test func theShimFailsWithTheMessage() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", ProvisionScript.dockerShim, "docker", "version"]
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 1)
        let stdout = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let stderr = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(stdout.hasPrefix("::error title=Docker is not available on Homerun::"))
        #expect(stderr.contains("container: or services:"))
        #expect(ProvisionScript.entrypoint.contains("sudo tee /usr/local/bin/docker"))
    }
}
}
