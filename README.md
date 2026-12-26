# Sync Release

一个用于将 GitHub Release 同步到 [AtomGit](https://atomgit.com) 和 [GitLab](https://gitlab.com) 的 GitHub Action。

## 快速用法

### 同步到 AtomGit

```yaml
- name: Sync release to AtomGit
  uses: jiacai2050/sync-release@v1
  with:
    tag: ${{ github.ref_name }}
    atomgit_token: ${{ secrets.ATOMGIT_TOKEN }}
    atomgit_project: ${{ github.repository }}
```

### 同步到 GitLab

```yaml
- name: Sync release to GitLab
  uses: jiacai2050/sync-release@v1
  with:
    tag: ${{ github.ref_name }}
    gitlab_token: ${{ secrets.GITLAB_TOKEN }}
    gitlab_project: ${{ github.repository }}
```

### 同步到 AtomGit 和 GitLab

同时传入两个 token：

```yaml
- name: Sync release mirrors
  uses: jiacai2050/sync-release@v1
  with:
    tag: ${{ github.ref_name }}
    atomgit_token: ${{ secrets.ATOMGIT_TOKEN }}
    atomgit_project: ${{ github.repository }}
    gitlab_token: ${{ secrets.GITLAB_TOKEN }}
    gitlab_project: ${{ github.repository }}
```

至少传入一个 token。两个 token 都传入时，Action 会先同步 AtomGit，再同步 GitLab；AtomGit 失败时不会继续同步 GitLab，GitLab 失败时 AtomGit 已经完成，但整个 Action 仍会失败。

## 参数

| 参数 | 必填 | 默认值 | 说明 |
|---|---|---|---|
| `tag` | 是 | | Release tag，如 `v1.2.0` |
| `atomgit_token` | 否 | | AtomGit API token；传入后同步 AtomGit |
| `atomgit_project` | 否 | `GITHUB_REPOSITORY` | AtomGit 项目路径 |
| `atomgit_user` | 否 | 项目 owner | git push 用的用户名。仓库属于组织时需要单独指定 |
| `upload_jobs` | 否 | `4` | 并发上传数 |
| `gitlab_token` | 否 | | GitLab API token；传入后同步 GitLab |
| `gitlab_project` | 否 | `GITHUB_REPOSITORY` | GitLab 项目路径 |

至少传入一个平台的 token。GitLab 会将 GitHub Release 附件上传到目标项目，并将项目内的上传地址挂到 Release。

## GitLab Token 权限

`gitlab_token` 用于调用 GitLab Releases API 创建或更新 Release，以及在 tag 尚未同步时创建 tag。

### 创建 fine-grained token

在 GitLab **Edit profile** → **Access** → **Personal access tokens** 中创建
**Fine-grained personal access token**，项目范围选择目标项目，并授予：

- **Release**：`Read`、`Create`、`Update`
- **Generic Packages**：`Create`
- **Code**：`Push`

生成后立即复制 token，并将其保存为 GitHub repository secret `GITLAB_TOKEN`。
token 所属用户仍需对目标项目拥有 `Developer` 或更高权限。

也可以使用 Project access token 或传统 Personal access token。传统 token 需要勾选 `api` scope，且 token 所属用户对目标项目拥有 `Developer` 或更高权限。

本 Action 会先向 GitLab 推送 tag，再将附件上传到 Generic Package Registry，最后通过 API 创建或更新 Release 并关联包下载地址，因此需要 `Code: Push`、`Generic Packages: Create` 和 Release 权限。不需要单独的 Repository Tags 权限。请将 token 保存为 GitHub Actions secret，例如 `GITLAB_TOKEN`。

## 执行流程

传入 `atomgit_token` 时：

1. 通过 git 推送 tag 到 AtomGit
2. 创建或更新 release，同步 GitHub 的 release 描述
3. 从 GitHub 下载 release 附件并发上传到 AtomGit（自动跳过源码归档）

传入 `gitlab_token` 时，先推送 GitLab tag，再将 GitHub Release 附件上传到 GitLab Generic Package Registry（包名为 `github-release`，版本为 tag 去掉开头的 `v`），最后创建或更新 GitLab Release 并关联这些包下载地址。GitLab tag 必须是 `vX.Y.Z` 或 `X.Y.Z` 格式。

两个 token 都传入时，两个平台会依次同步。

## 完整示例（配合 GoReleaser）

```yaml
name: Release

on:
  push:
    tags:
      - 'v*'

permissions:
  contents: write

jobs:
  goreleaser:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0
      - uses: actions/setup-go@v5
        with:
          go-version-file: go.mod
      - uses: goreleaser/goreleaser-action@v6
        with:
          args: release --clean
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}

  sync:
    needs: goreleaser
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0
      - uses: jiacai2050/sync-release@v1
        with:
          tag: ${{ github.ref_name }}
          atomgit_token: ${{ secrets.ATOMGIT_TOKEN }}
          atomgit_project: ${{ github.repository }}
          gitlab_token: ${{ secrets.GITLAB_TOKEN }}
          gitlab_project: ${{ github.repository }}
```

## 手动同步

通过 `workflow_dispatch` 手动同步指定 tag。只同步 GitLab 时可以省略 checkout 和 AtomGit token：

```yaml
name: Sync release

on:
  workflow_dispatch:
    inputs:
      tag:
        description: 'Release tag'
        required: true

jobs:
  sync:
    runs-on: ubuntu-latest
    steps:
      - uses: jiacai2050/sync-release@v1
        with:
          tag: ${{ inputs.tag }}
          gitlab_token: ${{ secrets.GITLAB_TOKEN }}
          gitlab_project: ${{ github.repository }}
```

## License

MIT
