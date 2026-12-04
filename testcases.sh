./build/bin/mine run --runtime build/runtime/ macos-apps/iterm2/Applications/MacPorts/iTerm2.app




cat <<'MERMAID' | ./build/bin/mine run --runtime build/runtime macos-apps/arm64/sketch - -f svg > flow.svg
flowchart TD
    %% ===== 定义全局样式 =====
    classDef startEnd fill:#e8f5e9,stroke:#43a047,stroke-width:2px,color:#1b5e20
    classDef process fill:#e3f2fd,stroke:#1e88e5,stroke-width:1.5px
    classDef decision fill:#fff3e0,stroke:#fb8c00,stroke-width:1.5px
    classDef db fill:#f3e5f5,stroke:#8e24aa,stroke-width:1.5px
    classDef doc fill:#e0f7fa,stroke:#00acc1,stroke-width:1.5px
    classDef human fill:#fce4ec,stroke:#d81b60,stroke-width:1.5px
    classDef error fill:#ffebee,stroke:#e53935,stroke-width:1.5px

    %% ===== 主流程开始 =====
    Start([开始: 收到发布请求]):::startEnd --> Plan[制定发布计划]:::process

    %% ===== 开发与代码提交泳道 =====
    subgraph DevTeam["开发团队"]
        direction TB
        Code[编写代码]:::process --> Commit[提交至 Git]:::process
        Commit --> PR[发起 Pull Request]:::process
    end

    Plan --> Code
    PR --> Review{代码审查通过？}:::decision
    Review -->|No| Fix[根据反馈修改]:::process
    Fix --> Commit
    Review -->|Yes| Merge[合并至主分支]:::process

    %% ===== CI 持续集成流水线 =====
    subgraph CIPipeline["CI 持续集成流水线"]
        direction TB
        Build[构建镜像]:::process --> UnitTest[运行单元测试]:::process
        UnitTest --> TestPass{单元测试通过？}:::decision
        TestPass -->|No| NotifyDev[通知开发者修复]:::error
        NotifyDev --> Code
        TestPass -->|Yes| SecurityScan[安全扫描]:::process
        SecurityScan --> ScanPass{扫描通过？}:::decision
        ScanPass -->|No| Block[阻断合并 / 告警]:::error
        Block --> Code
    end

    Merge --> Build

    %% ===== 测试与预发布环境 =====
    subgraph QAEnv["测试与预发布环境"]
        direction TB
        DeployStaging[部署至预发布环境]:::process --> IntegrationTest[集成测试]:::process
        IntegrationTest --> UAT[用户验收测试]:::human
        UAT --> UATPass{UAT 通过？}:::decision
        UATPass -->|No| BugReport[生成缺陷报告]:::doc
        BugReport --> NotifyDev
    end

    ScanPass -->|Yes| DeployStaging

    %% ===== 生产发布与监控 =====
    subgraph ProdEnv["生产环境"]
        direction TB
        Approve[人工发布审批]:::human --> DeployProd[部署至生产环境]:::process
        DeployProd --> SmokeTest[生产冒烟测试]:::process
        SmokeTest --> Monitor[实时监控]:::process
        Monitor --> Metrics[指标看板]:::db
        Metrics --> Alert{告警触发？}:::decision
        Alert -->|Yes| Rollback[自动回滚]:::error
        Rollback --> NotifyOps[通知运维团队]:::human
        Alert -->|No| Continue[持续运行]:::process
        Continue --> End([发布完成，进入运维期]):::startEnd
    end

    UATPass -->|Yes| Approve
    NotifyOps --> End

    %% ===== 跨子图的循环与反馈线 =====
    Alert -->|No| Monitor
    Continue -.->|周期性复盘| Plan
MERMAID


