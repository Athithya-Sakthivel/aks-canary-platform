# Verification
echo "=== Environment Verification ==="
echo "Java: $(java -version 2>&1 | head -n 1)"
echo "Maven: $(mvn -version 2>&1 | head -n 1)"
echo "Azure CLI: $(az version --query '"azure-cli"' -o tsv 2>/dev/null || echo unavailable)"
echo "OpenTofu: $(tofu version)"
echo "kubectl: $(kubectl version --client 2>&1 | head -n 1)"
echo "kind: $(kind version)"
echo "Helm: $(helm version --short)"
echo "Node.js: $(node --version)"
echo "npm: $(npm --version)"
echo "k6: $(k6 version)"
echo "argo rollouts plugin verison: $(kubectl argo rollouts version)"
echo "Playwright: $(cd azure-pipelines/tests/playwright && npx playwright --version)"
echo "cloudflared: $(cloudflared --version 2>&1 | head -n 1)"
echo "pre-commit: $(pre-commit --version)"


export TAG=$(date -u +%Y.%m.%d)
echo "$GIT_PAT" | docker login ghcr.io -u athithya-sakthivel --password-stdin
docker tag $(docker ps --format '{{.Image}}' | grep '^vsc-aks-canary-' | head -1) ghcr.io/athithya-sakthivel/aks-canary-platform-devcontainer:$TAG
docker push ghcr.io/athithya-sakthivel/aks-canary-platform-devcontainer:$TAG
docker inspect --format='{{index .RepoDigests 0}}' ghcr.io/athithya-sakthivel/autosre-devcontainer:$TAG
