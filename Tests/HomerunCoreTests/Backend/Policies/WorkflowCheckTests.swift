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
