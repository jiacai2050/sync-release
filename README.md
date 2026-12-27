# Sync Release

将 GitHub Release（含描述与附件）同步到 [AtomGit](https://atomgit.com) 和/或 [GitLab](https://gitlab.com) 的 GitHub Action。

## 用法

按需传入对应平台的 token（至少传一个）；目标仓库路径默认与当前 GitHub 仓库相同：

```yaml
- uses: actions/checkout@v7
  with:
    fetch-depth: 0 # push-tag: true 时需要
- name: Sync release
  uses: jiacai2050/sync-release@v1
  with:
    tag: ${{ github.ref_name }}
    atomgit-token: ${{ secrets.ATOMGIT_TOKEN }} # 可选
    gitlab-token: ${{ secrets.GITLAB_TOKEN }}   # 可选
```

> 两个 token 都传入时按 **AtomGit → GitLab** 顺序执行；AtomGit 失败会中止后续 GitLab 同步，GitLab 失败会使整个 Action 失败（已完成的 AtomGit 不回滚）。

## 参数

| 参数 | 必填 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `tag` | 是 | | Release tag，如 `v1.2.0` |
| `push-tag` | 否 | `true` | 是否推送 tag 到目标平台；设为 `false` 时目标平台须已有该 tag |
| `upload-jobs` | 否 | `4` | 附件并发上传数 |
| `atomgit-token` | 否* | | AtomGit API token，传入则同步 AtomGit |
| `atomgit-project` | 否 | `GITHUB_REPOSITORY` | AtomGit 项目路径（`owner/repo`） |
| `atomgit-user` | 否 | 项目 owner | AtomGit `git push` 用户名，组织仓库需显式指定 |
| `gitlab-token` | 否* | | GitLab API token，传入则同步 GitLab |
| `gitlab-project` | 否 | `GITHUB_REPOSITORY` | GitLab 项目路径（`namespace/project`） |
| `gitlab-package-name` | 否 | `release` | [GitLab Generic Package Registry](https://docs.gitlab.com/user/packages/generic_packages/) 包名 |

\* `atomgit-token` 与 `gitlab-token` 至少传入一个。

## 同步行为

1. `push-tag: true` 时通过 `git push` 推送 tag 到目标平台。
2. 下载 GitHub Release 附件（自动跳过源码归档）并并发上传：
   - **AtomGit**：直接上传为 Release 附件。
   - **GitLab**：上传至 Generic Package Registry（包名 `gitlab-package-name`，版本为 `tag`），并挂为 Release 链接。
3. 创建或更新目标平台的 Release（同步 GitHub Release 描述）。

## GitLab Token 权限

`gitlab-token` 所属账号需对目标项目拥有 `Developer` 及以上权限，支持以下任一种：

- **Fine-grained personal access token**（限定到目标项目）：
  - **Release**：`Read`、`Create`、`Update`
  - **Release Link**：`Create`、`Update`
  - **Package**：`Read`、`Create`
  - **Code**：`Push`（仅 `push-tag: true` 时需要）
- **传统 Personal / Project access token**：勾选 `api` scope。

## 常见场景

### 配合 GoReleaser 自动同步

```yaml
jobs:
  goreleaser:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0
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
          gitlab-token: ${{ secrets.GITLAB_TOKEN }}
```

### 手动同步指定 Tag

目标平台已有 tag 时可设 `push-tag: false` 并省略 checkout：

```yaml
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
```

## License

[MIT](./LICENSE)
