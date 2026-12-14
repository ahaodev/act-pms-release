# PMS Releaser

将发布制品和已有 Markdown 变更日志上传到 PMS 的 GitHub Actions / Forgejo Actions。根 Action 直接通过 shell 执行，不访问 Git。

变更日志的提取和 Git 提交收集由独立仓库 [`ahaodev/act-release-note`](https://github.com/ahaodev/act-release-note) 提供。

## Shell 使用

```bash
export ACCESS_TOKEN='your-token'
export RELEASE_URL='https://your-release-system.com/access/release'
bash scripts/pms-publish.sh ./app.apk v1.0.0 my-project my-package changelog.md
```

日志路径后接受可选参数 `[artifact_name] [os] [arch]`，默认分别为文件名、`android`、`universal`。运行需要 Bash 3.2+、curl（支持 `--fail-with-body`）以及 jq 或 Python 3。

## Actions（GitHub Actions / Forgejo Actions）

根 Action 使用 `composite` shell 直接调用 `scripts/pms-publish.sh`。GitHub Actions 与 Forgejo Actions 共用同一套定义；在 Forgejo 中将仓库引用替换为对应实例地址即可。先调用 `ahaodev/act-release-note` 生成 `changelog_file`，再传给发布 Action。使用前需完整 checkout，发布前需准备好制品。

```yaml
steps:
  - uses: actions/checkout@v4
    with:
      fetch-depth: 0
  - uses: ahaodev/act-release-note@main
    id: notes
    with:
      version: ${{ github.ref_name }}
  - uses: ahaodev/act-pms-releaser@main
    with:
      file_path: './app.apk'
      version: ${{ github.ref_name }}
      ref: ${{ github.ref }}
      ref_name: ${{ github.ref_name }}
      sha: ${{ github.sha }}
      changelog_file: ${{ steps.notes.outputs.changelog_file }}
      project_name: ${{ vars.PROJECT_NAME }}
      package_name: ${{ vars.PACKAGE_NAME }}
      access_token: ${{ secrets.ACCESS_TOKEN }}
      release_url: ${{ secrets.RELEASE_URL }}
```

发布 Action 通过输入接收运行上下文 `ref` / `ref_name` / `sha`；未传时回退到调用环境中的 `GITHUB_REF` / `GITHUB_REF_NAME` / `GITHUB_SHA`。生产环境建议将 `@main` 固定为已发布的 tag 或提交 SHA。

| PMS Action 输入 | 说明 | 默认值 |
|---|---|---|
| `file_path` | 制品文件路径 | 必填 |
| `version` | 发布版本，如 `v1.0.0` | 必填 |
| `project_name` / `package_name` | PMS 项目和包名称 | 必填 |
| `changelog_file` | Markdown 变更日志路径，可由 `ahaodev/act-release-note` 输出 | 必填 |
| `artifact_name` | 制品显示名称 | 文件名 |
| `os` / `arch` | 目标平台和架构 | `android` / `universal` |
| `access_token` / `release_url` | PMS 令牌和 API 地址 | 必填 |
| `ref` / `ref_name` / `sha` | Actions 运行上下文，供上传时填充 `drone_*` 字段 | 回退到 `GITHUB_REF` / `GITHUB_REF_NAME` / `GITHUB_SHA` |

## 行为说明

- **变更日志**：由 [`ahaodev/act-release-note`](https://github.com/ahaodev/act-release-note) 生成或提取，本仓库只读取传入的 Markdown 文件。
- **上传**：仅接受 HTTP 2xx、非 HTML 且为单个 JSON 值的响应；不重试。API 兼容字段 `drone_tag`、`drone_commit`、`drone_branch` 在 Actions 中取自运行上下文；不读取 `DRONE_*` 变量。
- **仓库地址**：旧仓库名 `ahaodev/pms-releaser` 已改为 `ahaodev/act-pms-releaser`；旧 `ahaodev/changelog-action` 引用改为 `ahaodev/act-release-note`。

## 测试

```bash
python3 -m unittest discover -s tests -v
```

测试需要 curl 和 Python 3；安装 jq 可额外验证 jq 路径。CI 同时测试 Linux 与 macOS。
