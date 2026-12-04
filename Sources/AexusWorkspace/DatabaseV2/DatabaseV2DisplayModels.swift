import Foundation
import AexusCore

// MARK: - Core DatabaseV2 Enum & Model Bilingual Display Helpers

internal extension DatabaseViewTypeV2 {
    var localizedDisplayName: String {
        switch self {
        case .list: return L10n.t("列表", "List")
        case .board: return L10n.t("看板", "Board")
        case .table: return L10n.t("表格", "Table")
        case .calendar: return L10n.t("日历", "Calendar")
        case .gallery: return L10n.t("画廊", "Gallery")
        case .timeline: return L10n.t("时间轴", "Timeline")
        }
    }

    var localizedShortLabel: String {
        switch self {
        case .list: return L10n.t("列表", "List")
        case .board: return L10n.t("看板", "Board")
        case .table: return L10n.t("表格", "Table")
        case .calendar: return L10n.t("日历", "Cal")
        case .gallery: return L10n.t("卡片", "Cards")
        case .timeline: return L10n.t("甘特", "Gantt")
        }
    }
}

internal extension FilterConjunction {
    var localizedDisplayName: String {
        switch self {
        case .and: return L10n.t("且", "And")
        case .or: return L10n.t("或", "Or")
        }
    }
}

internal extension DatabaseFilterOperator {
    var localizedDisplayName: String {
        switch self {
        case .equals: return L10n.t("等于", "is")
        case .notEquals: return L10n.t("不等于", "is not")
        case .contains: return L10n.t("包含", "contains")
        case .notContains: return L10n.t("不包含", "does not contain")
        case .startsWith: return L10n.t("开头是", "starts with")
        case .endsWith: return L10n.t("结尾是", "ends with")
        case .isEmpty: return L10n.t("为空", "is empty")
        case .isNotEmpty: return L10n.t("不为空", "is not empty")
        case .greaterThan: return ">"
        case .greaterThanOrEqual: return "≥"
        case .lessThan: return "<"
        case .lessThanOrEqual: return "≤"
        case .before: return L10n.t("早于", "is before")
        case .after: return L10n.t("晚于", "is after")
        case .onOrBefore: return L10n.t("不晚于", "is on or before")
        case .onOrAfter: return L10n.t("不早于", "is on or after")
        }
    }
}

internal extension FilterFieldTarget {
    func localizedDisplayName(in database: WorkspaceDatabase, config: DatabaseAdvancedConfig? = nil) -> String {
        switch self {
        case .title: return L10n.t("标题", "Title")
        case .status: return L10n.t("状态", "Status")
        case .priority: return L10n.t("优先级", "Priority")
        case .dueDate: return L10n.t("截止日期", "Due Date")
        case .isCompleted: return L10n.t("已完成", "Completed")
        case .isFlagged: return L10n.t("已标旗", "Flagged")
        case .tags: return L10n.t("标签", "Tags")
        case .createdAt: return L10n.t("创建时间", "Created")
        case .updatedAt: return L10n.t("更新时间", "Updated")
        case .property(let id):
            return database.properties.first(where: { $0.id == id })?.name ?? L10n.t("属性", "Property")
        case .formula(let id):
            return config?.formulas.first(where: { $0.id == id })?.name ?? L10n.t("公式", "Formula")
        case .relation(let id):
            return config?.relations.first(where: { $0.id == id })?.name ?? L10n.t("关联", "Relation")
        case .rollup(let id):
            return config?.rollups.first(where: { $0.id == id })?.name ?? L10n.t("汇总", "Rollup")
        }
    }
}

internal extension DateGroupGranularity {
    var localizedDisplayName: String {
        switch self {
        case .relative: return L10n.t("相对时间", "Relative")
        case .day: return L10n.t("按天", "Day")
        case .week: return L10n.t("按周", "Week")
        case .month: return L10n.t("按月", "Month")
        case .year: return L10n.t("按年", "Year")
        }
    }
}

internal extension GroupByField {
    func localizedDisplayName(in database: WorkspaceDatabase) -> String {
        switch self {
        case .none: return L10n.t("无", "None")
        case .status: return L10n.t("状态", "Status")
        case .priority: return L10n.t("优先级", "Priority")
        case .isCompleted: return L10n.t("完成状态", "Completion")
        case .dueDate(let g):
            return L10n.t("截止日期（\(g.localizedDisplayName)）", "Due Date (\(g.localizedDisplayName))")
        case .tags: return L10n.t("标签", "Tags")
        case .property(let id):
            return database.properties.first(where: { $0.id == id })?.name ?? L10n.t("属性", "Property")
        }
    }
}

internal extension DatabaseSummaryFunction {
    var localizedDisplayName: String {
        switch self {
        case .none: return L10n.t("无", "None")
        case .countAll: return L10n.t("计数全部", "Count all")
        case .countValues: return L10n.t("计数非空", "Count values")
        case .countUnique: return L10n.t("计数唯一值", "Count unique")
        case .countEmpty: return L10n.t("计数空值", "Count empty")
        case .percentNotEmpty: return L10n.t("非空占比", "Percent not empty")
        case .percentEmpty: return L10n.t("空值占比", "Percent empty")
        case .checkedCount: return L10n.t("已勾选", "Checked")
        case .uncheckedCount: return L10n.t("未勾选", "Unchecked")
        case .checkedPercent: return L10n.t("已勾选占比", "Percent checked")
        case .sum: return L10n.t("求和", "Sum")
        case .average: return L10n.t("平均值", "Average")
        case .median: return L10n.t("中位数", "Median")
        case .min: return L10n.t("最小值", "Min")
        case .max: return L10n.t("最大值", "Max")
        case .range: return L10n.t("极差", "Range")
        }
    }

    var localizedShortLabel: String {
        switch self {
        case .none: return ""
        case .countAll: return L10n.t("计数", "Count")
        case .countValues: return L10n.t("已填", "Filled")
        case .countUnique: return L10n.t("唯一", "Unique")
        case .countEmpty: return L10n.t("空值", "Empty")
        case .percentNotEmpty: return L10n.t("已填", "Filled")
        case .percentEmpty: return L10n.t("空值", "Empty")
        case .checkedCount: return L10n.t("完成", "Done")
        case .uncheckedCount: return L10n.t("待办", "Open")
        case .checkedPercent: return L10n.t("完成", "Done")
        case .sum: return L10n.t("求和", "Sum")
        case .average: return L10n.t("均值", "Avg")
        case .median: return L10n.t("中位", "Med")
        case .min: return L10n.t("最小", "Min")
        case .max: return L10n.t("最大", "Max")
        case .range: return L10n.t("极差", "Range")
        }
    }
}

internal extension ColumnSummaryResult {
    var localizedLabelAndValue: String {
        guard function != .none else { return "" }
        return "\(function.localizedShortLabel) \(formattedValue)"
    }
}

internal extension FormulaResultFormat {
    var localizedDisplayName: String {
        switch self {
        case .automatic: return L10n.t("自动", "Auto")
        case .number(let d): return L10n.t("数字（\(d)位小数）", "Number (\(d)dp)")
        case .currency(let s): return L10n.t("货币（\(s)）", "Currency (\(s))")
        case .percent: return L10n.t("百分比", "Percent")
        case .progressBar: return L10n.t("进度条", "Progress Bar")
        case .plainText: return L10n.t("文本", "Text")
        case .isoDate: return L10n.t("ISO 日期", "ISO Date")
        }
    }
}

internal extension TimelineZoomScale {
    var localizedDisplayName: String {
        switch self {
        case .day: return L10n.t("天", "Day")
        case .week: return L10n.t("周", "Week")
        case .month: return L10n.t("月", "Month")
        case .quarter: return L10n.t("季度", "Quarter")
        }
    }
}

internal extension SavedDatabaseViewTab {
    var localizedDisplayName: String {
        if name == viewType.displayName {
            return viewType.localizedDisplayName
        }
        return name
    }
}

internal extension DatabaseRowTemplate {
    var localizedDisplayName: String {
        switch name {
        case "Feature Spec": return L10n.t("功能规格", "Feature Spec")
        case "Bug Triage": return L10n.t("缺陷排查", "Bug Triage")
        case "Research Reading": return L10n.t("研究阅读", "Research Reading")
        default: return name
        }
    }
}

internal extension DatabaseItemGroup {
    func localizedTitle(in database: WorkspaceDatabase) -> String {
        if let colId = stageColumnId,
           let col = database.columns.first(where: { $0.id == colId }) {
            return col.localizedDisplayName
        }
        if let priority = groupPriority {
            return priority == .none
                ? L10n.t("无优先级", "No Priority")
                : L10n.t("\(priority.localizedDisplayName)优先级", "\(priority.localizedDisplayName) Priority")
        }
        switch key {
        case "all": return L10n.t("全部项目", "All Items")
        case "comp:open": return L10n.t("进行中", "In Progress")
        case "comp:done": return L10n.t("已完成", "Completed")
        case "tag:_none": return L10n.t("无标签", "No Tags")
        case "date:overdue": return L10n.t("已逾期", "Overdue")
        case "date:today": return L10n.t("今天", "Today")
        case "date:tomorrow": return L10n.t("明天", "Tomorrow")
        case "date:next7": return L10n.t("未来 7 天", "Next 7 Days")
        case "date:later": return L10n.t("更晚", "Later")
        case "date:none": return L10n.t("无日期", "No Date")
        default:
            break
        }
        if key.hasPrefix("prop:") {
            if key.hasSuffix(":_empty") {
                if title == "Empty" {
                    return L10n.t("空", "Empty")
                }
                if title.hasPrefix("No ") {
                    let propName = String(title.dropFirst(3))
                    return L10n.t("无\(propName)", "No \(propName)")
                }
            } else if key.hasSuffix(":true"), title.hasSuffix(": Yes") {
                let propName = String(title.dropLast(5))
                return L10n.t("\(propName)：是", "\(propName): Yes")
            } else if key.hasSuffix(":false"), title.hasSuffix(": No") {
                let propName = String(title.dropLast(4))
                return L10n.t("\(propName)：否", "\(propName): No")
            }
        }
        return title
    }
}

