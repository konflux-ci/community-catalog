# validate-fbc-images-resolvable pipeline

Tekton pipeline to validate a File-Based Catalog (FBC) by checking the availability of all its related images. It fetches an `ImageDigestMirrorSet` file from the component's source Git repository to resolve mirrors for unavailable images.

## Overview

The primary goal of this integration test is to ensure the integrity of an FBC image. It does this by:

1. Rendering the FBC using `opm` to extract a list of all related images.

2. Iterating through each related image and using `skopeo` to verify that it is available at its specified URL.

3. If an image is not available at its primary URL, the script checks for a mirror configuration in an `ImageDigestMirrorSet` (IDMS) file.

4. The pipeline passes if all images are either directly available or have a corresponding mirror configuration. It fails if any image is unavailable and has no mirror.

## Parameters

| Name | Description | Optional | Default value | 
 | ----- | ----- | ----- | ----- | 
| `SNAPSHOT` | A JSON string of an ApplicationSnapshot spec, provided by Konflux. It contains component details like the container image and source Git repository. | No | \- | 
| `PATH_TO_MIRROR_SET` | The path within the source Git repository to the `ImageDigestMirrorSet` configuration file. | Yes | `.tekton/images-mirror-set.yaml` | 
| `AUTH_SECRETS` | **String representation** of a JSON array containing secret name/namespace pairs for registry authentication. Must be provided as a valid JSON string. | Yes | `"[]"` | 
| `REPO_TOKEN` | The name of a Kubernetes Secret containing the access token needed to clone a private Git repository. | Yes | `""` | 
| `REPO_KEY` | The key within the `REPO_TOKEN` secret that holds the access token value. | Yes | `""` | 
| `RETRIES` | The maximum number of validation attempts for the validation task. | Yes | `"3"` | 
| `RETRY_INTERVAL` | The time to wait between retries for the validation task, in seconds. | Yes | `"600"` | 

## How It Works

The Pipeline runs three Tasks:

   * **`parse-metadata`**: Extracts the FBC image URL and source Git repository details from the `SNAPSHOT` parameter.

   * **`download-idms-file`**: Downloads the `ImageDigestMirrorSet` file from the source repository. It can use the `REPO_TOKEN` and `REPO_KEY` parameters to authenticate with private repositories.

   * **`run-fbc-validation`**: Validates the FBC image using the IDMS file and reads any Secrets referenced by `AUTH_SECRETS`.

## Dependencies

The pipeline uses multiple tasks, each with their own dependencies:

### validate-fbc-images-resolvable task
Runs on a `registry.access.redhat.com/ubi9/ubi:latest` base image and installs:

* **`opm v1.52.0`**: Used to render the FBC and list its contents.
* **`skopeo`**: Used to inspect remote container images and verify their availability.
* **`jq`**: Used to parse JSON and validate authentication data.
* **`yq v4.50.1`**: Used to parse the IDMS YAML content.
* **`kubectl v1.34.8`**: Downloaded and checksum-verified only when registry Secrets are requested; reads the referenced Secrets.

### parse-metadata task
Uses inline `jq` to parse the `SNAPSHOT` JSON parameter.

## Configuration and Usage

The pipeline can be invoked using an `IntegrationTestScenario` resource. You must update the `namespace`, `application`, and `resolverRef` sections to match your environment.

```yaml
apiVersion: appstudio.redhat.com/v1alpha1
kind: IntegrationTestScenario
metadata:
  name: fbc-validation-scenario
  namespace: your-application-namespace # IMPORTANT: Change this
spec:
  application: your-application-name # IMPORTANT: Change this
  params:
    # The `SNAPSHOT` param is provided automatically by the context so it does not need to be set explicitly.
    # Setting it here will cause a conflict and the PipelineRun will fail to start.
    # - name: SNAPSHOT
    #   value: "$(context.release.snapshot)"
    - name: PATH_TO_MIRROR_SET
      value: ".tekton/images-mirror-set.yaml" # Optional: Override the default path to your IDMS file
    - name: REPO_TOKEN
      value: "my-private-repo-secret" # Optional: Name of the secret for private repo access
    - name: REPO_KEY
      value: "token" # Optional: Key in the secret that holds the token
  resolverRef:
    resolver: git
    params:
      - name: url
        value: "https://github.com/konflux-ci/community-catalog.git"
      - name: revision
        value: "development"
      - name: pathInRepo
        value: "pipelines/validate-fbc-images-resolvable/validate-fbc-images-resolvable.yaml"
```

## AUTH_SECRETS Parameter Usage

The `AUTH_SECRETS` parameter allows you to specify multiple Kubernetes secrets containing registry authentication credentials. **Important: This parameter must be provided as a valid JSON string.**

Pipeline callers continue to pass `AUTH_SECRETS` unchanged. For direct Task callers,
see [how to migrate from `auth-json`](../../tasks/validate-fbc-images-resolvable/README.md#authentication-support).

### Correct Usage Examples

**Option 1: Multi-line JSON format (recommended)**
```yaml
    - name: AUTH_SECRETS
      value: |
        [
          {
            "name": "your-registry-secret",
            "namespace": "your-namespace"
          },
          {
            "name": "another-registry-secret",
            "namespace": "your-namespace"
          }
        ]
```

**Option 2: Single-line JSON format**
```yaml
    - name: AUTH_SECRETS
      value: "[{\"name\": \"your-registry-secret\", \"namespace\": \"your-namespace\"}, {\"name\": \"another-registry-secret\", \"namespace\": \"your-namespace\"}]"
```

### ❌ Invalid JSON format (causes validation error)

```yaml
    - name: AUTH_SECRETS
      value: |
        [
          {
            name: "your-registry-secret",  # Missing quotes around property name
            "namespace": "your-namespace"
          }
        ]
```

The validator rejects this input because JSON property names must be quoted.

### Requirements

- Each secret must be a valid Kubernetes `dockerconfigjson` secret
- The validation TaskRun service account needs `get` on the named Secrets. In each Secret namespace, restrict the Role to those Secrets using `resourceNames` and bind it to the TaskRun service account.
- The validator merges the registry credentials in a temporary file; it does not publish them as Task results
- The AUTH_SECRETS parameter must be valid JSON format
