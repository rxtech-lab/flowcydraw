# FlowcyDraw releases

Run **Create Release** in GitHub Actions. Leave **publish** unchecked to verify a candidate. For example, after the workflow lands on main, this runs an unpublished build.

```sh
gh workflow run release.yml --ref main -f publish=false -f next_version=0.1.0
```

The workflow builds and smoke-tests the Docker images, renders the Kubernetes resources offline and archives the Apple Silicon Mac app. Apple receives the signed app and DMG for notarization. The runner staples and verifies both tickets and runs Gatekeeper checks. A verification run creates no tag, release, uploaded DMG, registry push or cluster change.

## Signing

Use the organization secrets `BUILD_CERTIFICATE_BASE64`, `P12_PASSWORD`, `SIGNING_CERTIFICATE_NAME`, `APPLE_ID`, `APPLE_ID_PWD` and `APPLE_TEAM_ID`. The certificate must be a Developer ID Application identity. Install the matching Developer ID profile for `app.flowcy.draw` with Associated Domains and the `iCloud.app.flowcy.draw` container as a repository secret.

```sh
base64 -i FlowcyDraw.provisionprofile | gh secret set MACOS_PROVISIONING_PROFILE_BASE64 -R rxtech-lab/flowcydraw
```

The DMG workflow archives `FlowcyDrawDirect` for Developer ID distribution. With no profile, verification uses local entitlements with cloud sync disabled. Publication requires the profile. The profile applies only to the main app. Quick Look uses its own bundle ID. Set both repository variables `SPARKLE_FEED_URL` and `SPARKLE_PUBLIC_ED_KEY` to enable Sparkle. This workflow does not generate an appcast.

For the Mac App Store, archive `FlowcyDrawMac` in Xcode Cloud. It enables App Sandbox and omits Sparkle, native compiler toolchains and local CLI agent controls. Run `scripts/check-mac-store.py /path/to/FlowcyDraw.app` on the signed app to check the bundle and entitlements.

## Publishing

On main, check **publish** to create a stable GitHub release with the verified DMG. Supply a higher stable version with or without the leading v, or leave it blank for automatic versioning. The initial automatic version is v1.0.0. Breaking changes bump major, features bump minor, and fixes, performance improvements or reverts bump patch. For other changes supply an explicit version.

The release job uses `RELEASE_TOKEN` so the published event can start **Publish images and deploy**. Only the latest stable vMAJOR.MINOR.PATCH release proceeds. The workflow checks out the release commit, builds the images, runs the migration against a disposable local database and probes the running server before pushing version tags.

For stable tags, Xcode Cloud sets the iOS and Mac App Store marketing versions from the tag and uses its own build number. The direct download uses the same version and the GitHub Actions run number.

On first push, [set the visibility of each new GHCR package to Public](https://docs.github.com/en/packages/learn-github-packages/configuring-a-packages-access-control-and-visibility#configuring-visibility-of-packages-for-an-organization). The repository's visibility does not set package visibility. If anonymous access fails, rerun the failed jobs after changing visibility. The workflow verifies anonymous manifest access for every versioned image before promoting any image to `latest`.

## Kubernetes

### One-time local setup

With an administrator context on the target cluster, create the namespace and bind the existing `flowcy-github-release/github-deployer` service account to the release role.

```sh
kubectl apply -f deploy/kubernetes/bootstrap.yaml
```

Before releasing, provision the `flowcydraw-config` Secret in `flowcydraw` with the production `TURSO_DATABASE_URL` (libsql://), `TURSO_AUTH_TOKEN`, `NEXT_PUBLIC_APP_URL` (https://draw.flowcy.app) and a random `SESSION_SECRET` of at least 32 characters. The release role has no direct Secret permissions. Keep the bootstrap manifest outside the CI deployment step.

With cert-manager and the nginx ingress controller installed, point `draw.flowcy.app` at the ingress controller and allow public HTTP traffic on port 80 for HTTP-01 validation. Apply the namespaced Let's Encrypt Issuer locally.

```sh
kubectl apply -f deploy/kubernetes/issuer.yaml
kubectl -n flowcydraw wait --for=condition=Ready issuer/letsencrypt-prod --timeout=120s
```

When the Ingress is deployed, cert-manager requests and renews the certificate for `draw.flowcy.app` and manages the `flowcydraw-tls` Secret. Check issuance with `kubectl -n flowcydraw get certificate flowcydraw-tls`.

### Release deployment

Set `K8S_CONFIG_FILE_B64` to the base64 kubeconfig for the CI deployer. The workflow runs the version-specific migration Job and waits for completion before applying the Deployments, Services and Ingress. It waits for each rollout. Workloads use the exact release tag.

Preview all resources without a kubeconfig or cluster access.

```sh
./scripts/deploy.sh v1.2.3 --dry-run
```
