# PMS Releaser

支持三种运行方式：Shell 脚本、Docker 镜像和 Actions（GitHub Actions / Forgejo Actions）。两个独立功能是收集 Git 提交并生成 Markdown 变更日志，以及将制品和已有日志上传到 PMS；`pms-releaser.sh` 是组合入口。

## 独立使用

```bash
# 1. 收集 Git 记录；省略文件路径则输出到 stdout，无需 PMS 凭据
bash scripts/collect-changelog.sh v1.0.0 changelog.md

# 2. 上传制品和已有日志，不访问 Git
export ACCESS_TOKEN='your-token'
export RELEASE_URL='https://your-release-system.com/access/release'
bash scripts/pms-publish.sh ./app.apk v1.0.0 my-project my-package changelog.md

# 兼容旧入口：自动收集，再发布
bash scripts/pms-releaser.sh ./app.apk v1.0.0 my-project my-package
```

上传脚本在日志路径后接受可选参数 `[artifact_name] [os] [arch]`，默认分别为文件名、`android`、`universal`。组合入口的可选参数仍在项目和包名之后，第八个参数可传入已有日志以跳过收集。

收集只需 Bash 3.2+ 和 Git；无 Git 或不在仓库中时会生成最小化日志。上传需要 Bash 3.2+、curl（支持 `--fail-with-body`）以及 jq 或 Python 3。

## Actions（GitHub Actions / Forgejo Actions）

GitHub Actions 与 Forgejo Actions 共用同一套标准 Action 定义；在 Forgejo 中将仓库引用替换为对应实例地址即可。收集 Action 输出 `changelog_file`。使用前需完整 checkout；发布前需准备好制品。

```yaml
steps:
  - uses: actions/checkout@v4
    with:
      fetch-depth: 0
  - uses: ahaodev/pms-releaser/actions/changelog@main
    id: notes
    with:
      version: ${{ github.ref_name }}
  # 如需上传到 PMS，继续执行下面这一步
  - uses: ahaodev/pms-releaser@main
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

Forgejo Actions 的 Docker Action 只允许 `runs.env` 引用 `inputs` 上下文，因此发布 Action 的运行上下文（`ref` / `ref_name` / `sha`）必须由调用方通过输入传入；未传时回退到调用环境中的 `GITHUB_REF` / `GITHUB_REF_NAME` / `GITHUB_SHA`。

生产环境建议将 `@main` 固定为已发布的 tag 或提交 SHA。

| PMS Action 输入 | 说明 | 默认值 |
|---|---|---|
| `file_path` | 制品文件路径 | 必填 |
| `version` | 发布版本，如 `v1.0.0` | 必填 |
| `project_name` / `package_name` | PMS 项目和包名称 | 必填 |
| `changelog_file` | 工作区内的 Markdown 文件路径 | 可选；省略时按下文规则自动解析 |
| `artifact_name` | 制品显示名称 | 文件名 |
| `os` / `arch` | 目标平台和架构 | `android` / `universal` |
| `access_token` / `release_url` | PMS 令牌和 API 地址 | 必填 |
| `ref` / `ref_name` / `sha` | Actions 运行上下文，供上传时填充 `drone_*` 与日志范围 | 回退到 `GITHUB_REF` / `GITHUB_REF_NAME` / `GITHUB_SHA` |

## Docker

镜像内置所有运行依赖和三个命令：`collect-changelog`、`pms-publish`、`pms-releaser`（默认入口）。

```bash
# 独立收集到挂载的工作区
docker run --rm -v "$PWD:/workspace" -w /workspace \
  --entrypoint collect-changelog ghcr.io/ahaodev/pms-releaser:latest \
  v1.0.0 changelog.md

# 收集并上传；沿用前面的环境变量
docker run --rm -v "$PWD:/workspace" -w /workspace \
  -e ACCESS_TOKEN -e RELEASE_URL ghcr.io/ahaodev/pms-releaser:latest \
  ./app.apk v1.0.0 my-project my-package
```

镜像默认使用 root，以访问 CI 制品；可用 `--user` 指定有相应文件权限的用户。Git 信任路径为 `/workspace` 和 `/github/workspace`。

## 行为说明

- **日志来源**：组合脚本和 changelog Action 优先提取 `CHANGELOG.md` 中当前版本的二级标题章节（如 `## [1.2.3] - 2026-11-10` 或 `## v1.2.3`）。匹配忽略版本开头的 `v`，预发布版本独立匹配；缺少文件或版本章节时回退到 Git 提交。章节不可读、为空或重复时停止；显式传入 `changelog_file` 则使用全文，不回退。源文件不会修改。
- **日志范围**：目标依次取版本标签、CI 提供的提交 SHA、`HEAD`；Actions 会传入运行上下文中的提交 SHA。基线是完整祖先图中最近的前序标签，不按版本号排序。
- **分类**：按标题前缀区分大小写。支持 `feat/feature`、`fix/bugfix`、`docs/doc`、`style/format`、`refactor`、`perf/performance`、`test`、`build/ci/cd`、`chore`；其余归入其他变更。
- **浅克隆**：尝试从 `origin` 补齐历史和标签，失败或遇到权限、所有权等 Git 错误时停止。建议 `fetch-depth: 0`。
- **上传**：仅接受 HTTP 2xx、非 HTML 且为单个 JSON 值的响应；不重试。API 兼容字段 `drone_tag`、`drone_commit`、`drone_branch` 在 Actions 中取自运行上下文；不读取 `DRONE_*` 变量。

`collect-changelog.sh` 始终收集 Git 记录；`pms-publish.sh` 只上传指定文件。

## 测试

```bash
python3 -m unittest discover -s tests -v
```

测试需要 Git、curl 和 Python 3；安装 jq 可额外验证 jq 路径。CI 测试 Linux/macOS，并在 Linux 构建和检查 Docker 镜像。
