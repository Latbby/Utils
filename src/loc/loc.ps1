<#
.SYNOPSIS
统计 git 仓库按时间、按作者的代码提交行数

.DESCRIPTION
基于 git log --numstat 统计新增/删除行数，按时间粒度分组输出带边框的表格，
同一时间内按新增行数降序排列（行数最多的排最前）。
用法（通过 loc.cmd 调用）：loc.cmd -A 作者 -D 时间 [-By 粒度]

.PARAMETER Author
作者/用户名过滤（-A）：all 表示所有作者；其他值忽略大小写的模糊匹配；
不传则默认只统计当前 git 用户（git config user.name）。

.PARAMETER Date
时间过滤（-D）：all 全部时间 / yyyy-M-d 某天 / yyyy-M 某月 / yyyy 某年（月和日可省略前导零，如 2026-8-5、2026-8）；不传默认今天。

.PARAMETER By
统计粒度：day 按天、month 按月、year 按年。默认按天（day）。

.EXAMPLE
loc                            查看自己今天按天
loc -A all                     查看所有人今天按天
loc -D 2026-08-05              查看自己某天
loc -D 2026-07                 查看自己某月
loc -D 2026 -By month          查看自己某年按月
loc -A all -D 2026 -By month   查看所有人某年按月
loc -A zhong                   模糊匹配作者
#>
param(
    [switch]$Help,
    [string]$Author = "",
    [string]$Date = (Get-Date -Format "yyyy-MM-dd"),
    [ValidateSet("day", "month", "year")]
    [string]$By = "day"
)

$ErrorActionPreference = "Stop"

# ---- 帮助输出：loc --help / -Help / -h ----
# pwsh 下 --help 会绑定到 $Author（而非 $Help），需一并识别
if ($Help -or $Author -eq "--help") {
    Write-Host @"
loc - 统计 git 仓库按时间、按作者的代码提交行数

用法：
  loc [-A 作者] [-D 时间] [-By 粒度]

参数：
  -A 作者    作者/用户名过滤：all 表示所有作者；其他值忽略大小写的模糊匹配；
             不传则默认只统计当前 git 用户（git config user.name）。
  -D 时间    时间过滤：all 全部时间 / yyyy-M-d 某天 / yyyy-M 某月 / yyyy 某年
             （月和日可省略前导零，如 2026-8-5、2026-8）；不传默认今天。
  -By 粒度   统计粒度：day 按天、month 按月、year 按年。默认按天（day）。
  -h, -Help, --help  显示本帮助信息。

示例：
  loc                            查看自己今天按天
  loc -A all                     查看所有人今天按天
  loc -D 2026-08-05              查看自己某天
  loc -D 2026-07                 查看自己某月
  loc -D 2026 -By month          查看自己某年按月
  loc -A all -D 2026 -By month   查看所有人某年按月
  loc -A zhong                   模糊匹配作者

输出：
  带边框表格，列为 时间 / 作者 / 新增 / 删除 / 合计；
  时间按升序，组内按新增（其次删除）行数降序；统计范围覆盖所有分支。
"@
    exit 0
}

# 时间参数默认今天；显式传空串也回落到今天（大小写不敏感）
if ($Date -eq "") {
    $Date = (Get-Date -Format "yyyy-MM-dd")
}

# -A all 表示查看所有作者（不做过滤）；记录是否显式传过 -A，避免回落到默认当前用户
$authorExplicit = [bool]$Author
if ($Author -eq "all") {
    $Author = ""
}

# 未指定作者时默认只统计当前 git 用户（git config user.name）
if (-not $Author -and -not $authorExplicit) {
    $prevEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $Author = (git config user.name)
    [Console]::OutputEncoding = $prevEncoding
}

# ---- 表格绘制工具函数 ----

# 计算字符串显示宽度（中文等全角字符占 2 格，英文/数字占 1 格）
function Get-DisplayWidth([string]$text) {
    $width = 0
    foreach ($ch in $text.ToCharArray()) {
        # 码点大于 0x2E7F 视为全角字符（覆盖 CJK、全角标点等）
        if ([int]$ch -gt 0x2E7F) { $width += 2 } else { $width += 1 }
    }
    return $width
}

# 绘制带边框表格：入参为表头数组和数据行集合（每行为字符串数组），列宽按内容自适应，内容左对齐；
# SeparatorAfter 为数据行索引集合，在这些行之后追加一条横向分割线
function Write-BorderTable([string[]]$Headers, $DataRows, [int[]]$SeparatorAfter = @()) {
    # GBK(936) 控制台下方框字符按全角渲染会导致错位，改用 ASCII 边框；其余环境用 Unicode 框线
    $isGbk = [Console]::OutputEncoding.CodePage -eq 936
    if ($isGbk) {
        $h = "-"; $v = "|"; $tl = "+"; $tm = "+"; $tr = "+"; $ml = "+"; $mm = "+"; $mr = "+"; $bl = "+"; $bm = "+"; $br = "+"
    }
    else {
        $h = "─"; $v = "│"; $tl = "┌"; $tm = "┬"; $tr = "┐"; $ml = "├"; $mm = "┼"; $mr = "┤"; $bl = "└"; $bm = "┴"; $br = "┘"
    }
    $colCount = $Headers.Count
    # 计算每列最大内容宽度（表头与所有数据行取最大值）
    $colWidths = @()
    for ($i = 0; $i -lt $colCount; $i++) {
        $w = Get-DisplayWidth $Headers[$i]
        foreach ($row in $DataRows) {
            $rw = Get-DisplayWidth ([string]$row[$i])
            if ($rw -gt $w) { $w = $rw }
        }
        $colWidths += $w
    }
    # 横线生成：left 起始符、mid 列间连接符、right 结束符
    $hLine = { param($left, $mid, $right)
        $s = $left
        for ($i = 0; $i -lt $colCount; $i++) {
            $s += ($h * ($colWidths[$i] + 2))
            $s += $(if ($i -lt $colCount - 1) { $mid } else { $right })
        }
        return $s
    }
    # 单元格行生成：按显示宽度补空格实现左对齐
    $rowLine = { param($row)
        $s = $v
        for ($i = 0; $i -lt $colCount; $i++) {
            $text = [string]$row[$i]
            $pad = $colWidths[$i] - (Get-DisplayWidth $text)
            $s += (" " + $text + (" " * $pad) + " " + $v)
        }
        return $s
    }
    Write-Host (& $hLine $tl $tm $tr)
    Write-Host (& $rowLine $Headers)
    Write-Host (& $hLine $ml $mm $mr)
    $rowIndex = 0
    foreach ($row in $DataRows) {
        Write-Host (& $rowLine $row)
        if ($SeparatorAfter -contains $rowIndex) {
            Write-Host (& $hLine $ml $mm $mr)
        }
        $rowIndex++
    }
    Write-Host (& $hLine $bl $bm $br)
}

# ---- 解析日期参数：all 全部时间、yyyy-MM-dd 某天、yyyy-MM 某月、yyyy 某年，得到统计区间（含头不含尾） ----
$sinceDate = $null
$untilDate = $null
if ($Date -eq "all") {
    # 全部时间：不设置时间范围，统计所有提交
    $sinceDate = $null
    $untilDate = $null
}
elseif ($Date -match "^(\d{4})-(\d{1,2})-(\d{1,2})$") {
    # 单天：统计当天 00:00 到次日 00:00（支持省略前导零；先校验日期合法性；.Date 归一化到零点，避免残留当前时间导致边界错位）
    $year = [int]$Matches[1]
    $month = [int]$Matches[2]
    $day = [int]$Matches[3]
    try { $validDate = (Get-Date -Year $year -Month $month -Day $day).Date } catch { Write-Error "日期参数无效：$Date" }
    $sinceDate = $validDate
    $untilDate = $validDate.AddDays(1)
}
elseif ($Date -match "^(\d{4})-(\d{1,2})$") {
    # 单月：统计当月 1 号到下月 1 号（支持省略前导零；先校验年月合法性；.Date 归一化到零点）
    $year = [int]$Matches[1]
    $month = [int]$Matches[2]
    try { $validMonth = (Get-Date -Year $year -Month $month -Day 1).Date } catch { Write-Error "日期参数无效：$Date" }
    $sinceDate = $validMonth
    $untilDate = $validMonth.AddMonths(1)
}
elseif ($Date -match "^(\d{4})$") {
    # 单年：统计当年 1 月 1 号到次年 1 月 1 号（.Date 归一化到零点）
    $year = [int]$Matches[1]
    $sinceDate = (Get-Date -Year $year -Month 1 -Day 1).Date
    $untilDate = $sinceDate.AddYears(1)
}
else {
    Write-Error "日期参数格式不正确，支持 all / yyyy-M-d（某天，可省略前导零）/ yyyy-M（某月）/ yyyy（某年）"
}

# 统计粒度对应的周期取值表达式（day 取完整日期、month 取 yyyy-MM、year 取 yyyy）
$groupScript = switch ($By) {
    "month" { { $_.Date.Substring(0, 7) } }
    "year"  { { $_.Date.Substring(0, 4) } }
    default { { $_.Date } }
}

# ---- 组装 git log 参数（不做时间过滤，改为解析时按作者日期精确过滤，保证与表格展示日期一致）；统计所有分支 ----
$logArgs = @("log", "--all", "--numstat", "--date=short", "--pretty=format:%ad|%an")

$rows = New-Object System.Collections.Generic.List[object]
$currentDate = ""
$currentAuthor = ""
$matchRange = $true
# git 输出按 UTF-8 解码（作者名/日期均为 ASCII，中文文件名不参与解析）；读取后恢复控制台编码，避免影响中文输出
$prevEncoding = [Console]::OutputEncoding
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
foreach ($line in (git @logArgs)) {
    if ($line -match "^\d{4}-\d{2}-\d{2}\|") {
        # 头部行：记录当前提交的日期和作者，并按作者/日期判断是否在统计范围内
        $currentDate, $currentAuthor = $line -split "\|"
        # 作者过滤：-like 默认忽略大小写，支持模糊匹配
        $matchAuthor = if ($Author) { $currentAuthor -like "*$Author*" } else { $true }
        if ($sinceDate) {
            # 按作者日期精确过滤，与表格展示日期保持一致
            $commitDate = [datetime]::ParseExact($currentDate, "yyyy-MM-dd", $null)
            $matchRange = $matchAuthor -and $commitDate -ge $sinceDate -and $commitDate -lt $untilDate
        }
        else {
            $matchRange = $matchAuthor
        }
    }
    elseif ($matchRange -and $line -match "^(\d+)\t(\d+)\t") {
        # 数据行：累计新增/删除行数（跳过 -  - 的二进制文件行）
        $rows.Add([pscustomobject]@{
                Date   = $currentDate
                Author = $currentAuthor
                Add    = [int]$Matches[1]
                Del    = [int]$Matches[2]
            })
    }
}
[Console]::OutputEncoding = $prevEncoding

if ($rows.Count -eq 0) {
    Write-Host "统计范围（$Date）内没有提交记录"
    exit 0
}

# ---- 按 周期+作者 汇总新增/删除行数 ----
$result = $rows | Group-Object $groupScript, Author | ForEach-Object {
    $key = $_.Name -split ","
    # Measure-Object 求和返回 double，这里统一转成 int 便于展示
    $addSum = [int](($_.Group | Measure-Object -Property Add -Sum).Sum)
    $delSum = [int](($_.Group | Measure-Object -Property Del -Sum).Sum)
    [pscustomobject]@{
        Period = $key[0]
        Author = $key[1]
        Add    = $addSum
        Del    = $delSum
        Total  = $addSum + $delSum
    }
}

# ---- 输出单个带边框表格：时间作为第一列，按时间升序、组内按新增行数（其次删除行数）降序 ----
Write-Host ""
Write-Host ("统计范围：{0}，作者：{1}，粒度：{2}" -f $Date, $(if ($Author) { $Author } else { "全部" }), $By)
$dataRows = @()
$lastGroup = $result | Group-Object Period | Sort-Object Name
foreach ($period in $lastGroup) {
    $first = $true
    foreach ($item in ($period.Group | Sort-Object Add, Del -Descending)) {
        # 同一时间段只在该组第一行显示时间，其余留空实现"合并单元格"效果
        $periodText = if ($first) { [string]$item.Period } else { "" }
        $dataRows += ,@($periodText, [string]$item.Author, [string]$item.Add, [string]$item.Del, [string]$item.Total)
        $first = $false
    }
}
Write-BorderTable @("时间", "作者", "新增", "删除", "合计") $dataRows
