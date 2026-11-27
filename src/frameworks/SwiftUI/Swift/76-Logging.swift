// SPDX-License-Identifier: MIT
public import os.log
import MineSwiftUIHosting

public enum Log {
    public static var runtimeIssuesLog: OSLog { mine_hosting_runtime_issues_log()! }
}
