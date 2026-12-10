import { t } from './ui';

export const summaryOptions = ['none', 'count', 'count_values', 'count_unique', 'empty', 'percent_empty',
  'percent_filled', 'checked', 'unchecked', 'checked_percent', 'sum', 'average', 'median', 'min', 'max', 'range'];

export function summaryName(value: string): string {
  const labels: Record<string, [string, string]> = { none: ['无', 'None'], countAll: ['计数全部', 'Count all'],
    countValues: ['计数非空', 'Count values'], countUnique: ['计数唯一值', 'Count unique'], countEmpty: ['计数空值', 'Count empty'],
    percentEmpty: ['空值占比', 'Percent empty'], percentNotEmpty: ['非空占比', 'Percent not empty'], checkedCount: ['已勾选', 'Checked'],
    uncheckedCount: ['未勾选', 'Unchecked'], checkedPercent: ['已勾选占比', 'Percent checked'], sum: ['求和', 'Sum'],
    average: ['平均值', 'Average'], median: ['中位数', 'Median'], min: ['最小值', 'Min'], max: ['最大值', 'Max'], range: ['极差', 'Range'],
    earliestDate: ['最早日期', 'Earliest'], latestDate: ['最晚日期', 'Latest'], dateRange: ['日期跨度', 'Date Range'] };
  const aliases: Record<string, string> = { count: 'countAll', count_values: 'countValues', count_unique: 'countUnique', empty: 'countEmpty', percent_empty: 'percentEmpty', percent_filled: 'percentNotEmpty', checked: 'checkedCount', unchecked: 'uncheckedCount', checked_percent: 'checkedPercent' };
  const label = labels[aliases[value] ?? value];
  return label ? t(...label) : value;
}
