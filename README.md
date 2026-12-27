# Sync Release

一个用于将 GitHub Release 同步到 [AtomGit](https://atomgit.com) 和 [GitLab](https://gitlab.com) 的 GitHub Action。

## 快速用法

### 同步到 AtomGit

```yaml
- name: Sync release to AtomGit
  uses: jiacai2050/sync-release@v1
  with:
    tag: ${{ github.ref_name }}
    atomgit-token: ${{ secrets.ATOMGIT_TOKEN }}
    atomgit-project: ${{ github.repository }}
```

### 同步到 GitLab

```yaml
- name: Sync release to GitLab
  uses: jiacai2050/sync-release@v1
  with:
    tag: ${{ github.ref_name }}
    gitlab-token: ${{ secrets.GITLAB_TOKEN }}
    gitlab-project: ${{ github.repository }}
```

### 同步到 AtomGit 和 GitLab

同时传入两个 token：

```yaml
- name: Sync release mirrors
  uses: jiacai2050/sync-release@v1
  with:
    tag: ${{ github.ref_name }}
    atomgit-token: ${{ secrets.ATOMGIT_TOKEN }}
    atomgit-project: ${{ github.repository }}
    gitlab-token: ${{ secrets.GITLAB_TOKEN }}
    gitlab-project: ${{ github.repository }}
```

至少传入一个 token。两个 token 都传入时，Action 会先同步 AtomGit，再同步 GitLab；AtomGit 失败时不会继续同步 GitLab，GitLab 失败时 AtomGit 已经完成，但整个 Action 仍会失败。

## 参数

### 通用

| 参数 | 必填 | 默认值 | 说明 |
|---|---|---|---|
| `tag` | 是 | | Release tag，如 `v1.2.0` |
| `push-tag` | 否 | `true` | 是否推送 tag 到目标平台；设为 `false` 时 tag 须已存在 |
| `upload-jobs` | 否 | `4` | 并发上传数 |

### AtomGit

| 参数 | 必填 | 默认值 | 说明 |
|---|---|---|---|
| `atomgit-token` | 否 | | AtomGit API token；传入后同步 AtomGit |
| `atomgit-project` | 否 | `GITHUB_REPOSITORY` | 项目路径，格式为 `owner/repo`，如 `jiacai2050/menshen` |
| `atomgit-user` | 否 | 项目 owner | git push 用的用户名。仓库属于组织时需要单独指定 |

### GitLab

| 参数 | 必填 | 默认值 | 说明 |
|---|---|---|---|
| `gitlab-token` | 否 | | GitLab API token；传入后同步 GitLab |
| `gitlab-project` | 否 | `GITHUB_REPOSITORY` | 项目路径，格式为 `namespace/project`，如 `jiacai2050/menshen` |
| `gitlab-package-name` | 否 | `release` | GitLab Generic Package Registry 包名 |

至少传入一个平台的 token。GitLab 会将 GitHub Release 附件上传到目标项目，并将项目内的上传地址挂到 Release。

## GitLab Token 权限

`gitlab-token` 用于推送 tag、上传附件及同步 GitLab Release。

### 创建 fine-grained token

在 GitLab **Edit profile** → **Access** → **Personal access tokens** 中创建
**Fine-grained personal access token**，项目范围选择目标项目，并授予：

- **Release**：`Read`、`Create`、`Update`
- **Release Link**：`Create`、`Update`
- **Package**：`Read`、`Create`
- **Code**：`Push`（仅 `push-tag: true` 时需要）

生成后立即复制 token，并将其保存为 GitHub repository secret `GITLAB_TOKEN`。
token 所属用户仍需对目标项目拥有 `Developer` 或更高权限。

也可以使用 Project access token 或传统 Personal access token。传统 token 需要勾选 `api` scope，且 token 所属用户对目标项目拥有 `Developer` 或更高权限。

## 执行流程

传入 `atomgit-token` 时：

1. `push-tag` 为 `true` 时，通过 git 推送 tag 到 AtomGit
2. 创建或更新 release，同步 GitHub 的 release 描述
3. 从 GitHub 下载 release 附件并发上传到 AtomGit（自动跳过源码归档）

传入 `gitlab-token` 时，按 `push-tag` 决定是否推送 tag，再将 GitHub Release 附件上传到 GitLab Generic Package Registry（包名由 `gitlab-package-name` 指定，版本为 tag），最后创建或更新 GitLab Release 并关联这些包下载地址。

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
          atomgit-token: ${{ secrets.ATOMGIT_TOKEN }}
          atomgit-project: ${{ github.repository }}
          gitlab-token: ${{ secrets.GITLAB_TOKEN }}
          gitlab-project: ${{ github.repository }}
```

## 手动同步

通过 `workflow_dispatch` 手动同步指定 tag。`push-tag` 为 `true` 时需要先 checkout；如果目标平台已有 tag，可以设置 `push-tag: false` 省略 checkout：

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
          push-tag: false
          gitlab-token: ${{ secrets.GITLAB_TOKEN }}
          gitlab-project: ${{ github.repository }}
```

## License

[MIT](./LICENSE)
