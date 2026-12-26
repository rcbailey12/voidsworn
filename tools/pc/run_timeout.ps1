# Run a program with a ceiling (PC watchdog). Agent runs also stop when progress stalls (issue 818).
# The program's output goes to this window (so "tmo.bat ... > log.txt 2>&1" captures it).
# Call it through tools\pc\tmo.bat <seconds> <exe> [args ...]: the bat hands the whole command line over in TMO_ARGS, so
# arguments that start with "-" or "--" reach the program untouched (PowerShell would read them as its own parameters).
param([switch]$LibraryOnly)
$ErrorActionPreference = 'Stop'

# runner_stall_tests.js runs this decision with fake clocks on Linux CI and probes real processes on Windows.
function Get-StopReason($Elapsed, $Idle, $Ceiling, $StallMinutes) {
  if ($Elapsed -ge $Ceiling) { return 'CEILING' }
  if ($Idle -ge ($StallMinutes * 60)) { return "STALLED after $StallMinutes min" }
  return ''
}
function Get-RunProgress($Repo, $Logs) {
  $files = @{}
  $dirs = New-Object 'System.Collections.Generic.Stack[string]'
  $dirs.Push($Repo)
  while ($dirs.Count) {
    foreach ($f in (Get-ChildItem -LiteralPath $dirs.Pop() -Force -ErrorAction SilentlyContinue)) {
      # Reading git status may touch its index; Git housekeeping must not keep a silent agent alive.
      # Do not follow junctions outside this run's checkout.
      if ($f.Name -eq '.git' -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
      if ($f.PSIsContainer) { $dirs.Push($f.FullName) }
      else { $files[$f.FullName] = "$($f.LastWriteTimeUtc.Ticks):$($f.Length)" }
    }
  }
  $head = (& git.exe -C $Repo rev-parse --verify HEAD 2>$null) -join ''
  $bytes = @{}
  foreach ($path in $Logs) {
    $f = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    $bytes[$path] = if ($f) { $f.Length } else { 0 }
  }
  return @{ Files = $files; Head = $head; Bytes = $bytes }
}
function Test-RunProgress($Before, $After) {
  if ($After.Head -and $After.Head -ne $Before.Head) { return $true }
  if ($After.Files.Count -ne $Before.Files.Count) { return $true }
  foreach ($key in $After.Files.Keys) {
    if (-not $Before.Files.ContainsKey($key) -or $Before.Files[$key] -ne $After.Files[$key]) { return $true }
  }
  foreach ($key in $After.Bytes.Keys) {
    if ($After.Bytes[$key] -gt $Before.Bytes[$key]) { return $true }
  }
  return $false
}
function Get-StepOutputStamp($Path) {
  # Record nonempty files, not the directory timestamp. Stale evidence stays on disk but cannot pass.
  $stamp = @{}
  $todo = New-Object 'System.Collections.Generic.Stack[string]'
  $todo.Push($Path)
  while ($todo.Count) {
    $item = Get-Item -LiteralPath $todo.Pop() -Force -ErrorAction SilentlyContinue
    if (-not $item -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
    if ($item.PSIsContainer) {
      foreach ($child in (Get-ChildItem -LiteralPath $item.FullName -Force)) { $todo.Push($child.FullName) }
    } elseif ($item.Length -gt 0) {
      $stamp[$item.FullName] = "$($item.LastWriteTimeUtc.Ticks):$($item.Length)"
    }
  }
  return $stamp
}
function Save-RunResume($Repo, $Out, $Logs, $Reason, $Base) {
  $utf8 = New-Object Text.UTF8Encoding($false)
  $changed = @(& git.exe --no-optional-locks -C $Repo -c core.quotepath=off diff --name-only $Base -- 2>$null)
  $changed += @(& git.exe --no-optional-locks -C $Repo -c core.quotepath=off ls-files --others --exclude-standard 2>$null)
  $changed = @($changed | Sort-Object -Unique)
  $note = "## Runner resume note (issue 818)`nStop reason: $Reason`n`nChanged files (from run base $Base):`n"
  if ($changed.Count) { $note += ($changed | ForEach-Object { "- $_" }) -join "`n" }
  else { $note += '(none)' }
  foreach ($path in $Logs) {
    $note += "`n`nLast log lines ($([IO.Path]::GetFileName($path))):`n"
    if (Test-Path -LiteralPath $path) {
      $tail = @(Get-Content -LiteralPath $path -Tail 12 -ErrorAction SilentlyContinue | ForEach-Object {
        $line = [string]$_; if ($line.Length -gt 400) { $line = $line.Substring(0, 400) + ' [cut]' }; $line
      })
      $note += $tail -join "`n"
    } else { $note += '(no output)' }
  }
  $note += "`n## End runner resume note`n"
  [IO.File]::WriteAllText((Join-Path $Out 'resume.txt'), $note, $utf8)
  [IO.File]::WriteAllText((Join-Path $Out 'stop_reason.txt'), $Reason, $utf8)
}
# taskkill /T uses process enumeration that can be denied in the Codex sandbox, even for our own children.
# Toolhelp needs no WMI access. Keep process handles, not just PIDs, so a reused PID can never target another job.
function Initialize-RunTree {
  if ('RunnerProcessSnapshot' -as [type]) { return }
  Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
public static class RunnerProcessSnapshot {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  struct Entry {
    public uint size, usage, id; public UIntPtr heap; public uint module, threads, parent;
    public int priority; public uint flags;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string exe;
  }
  [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint id);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool Process32FirstW(IntPtr h, ref Entry e);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool Process32NextW(IntPtr h, ref Entry e);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  public static Dictionary<int, int> Parents() {
    IntPtr h = CreateToolhelp32Snapshot(2, 0);
    if (h == new IntPtr(-1)) throw new Win32Exception();
    try {
      var result = new Dictionary<int, int>();
      var e = new Entry(); e.size = (uint)Marshal.SizeOf(typeof(Entry));
      if (!Process32FirstW(h, ref e)) throw new Win32Exception();
      do { result[(int)e.id] = (int)e.parent; } while (Process32NextW(h, ref e));
      if (Marshal.GetLastWin32Error() != 18) throw new Win32Exception();
      return result;
    } finally { CloseHandle(h); }
  }
}

// The child cannot do GPU work until its identity is in the claim. The startup job
// kills it if the watchdog dies during that handoff. The same job accounts for the whole step tree.
public sealed class RunnerStep : IDisposable {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  struct StartupInfo {
    public int size;
    public string reserved, desktop, title;
    public int x, y, xSize, ySize, xChars, yChars, fill, flags;
    public short show, reservedSize;
    public IntPtr reservedData, input, output, error, attributes;
  }
  [StructLayout(LayoutKind.Sequential)]
  struct ProcessInfo { public IntPtr process, thread; public int pid, tid; }
  [StructLayout(LayoutKind.Sequential)]
  struct JobLimits {
    public long processTime, jobTime;
    public uint flags;
    public UIntPtr minWorkSet, maxWorkSet;
    public uint maxProcesses;
    public UIntPtr affinity;
    public uint priority, scheduling;
    public ulong readOps, writeOps, otherOps, readBytes, writeBytes, otherBytes;
    public UIntPtr processMemory, jobMemory, peakProcessMemory, peakJobMemory;
  }
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateJobObject(IntPtr security, string name);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr OpenJobObject(uint access, bool inherit, string name);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr job, int kind, ref JobLimits limits, int size);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool UpdateProcThreadAttribute(IntPtr list, uint flags, IntPtr attribute, IntPtr value, IntPtr size, IntPtr previous, IntPtr returned);
  [DllImport("kernel32.dll")] static extern void DeleteProcThreadAttributeList(IntPtr list);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CreateProcess(
    string application, StringBuilder command, IntPtr processSecurity, IntPtr threadSecurity, bool inherit, uint flags,
    IntPtr environment, string cwd, ref StartupInfo startup, out ProcessInfo process);
  [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int number);
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool DuplicateHandle(IntPtr source, IntPtr handle, IntPtr target, out IntPtr copy, uint access, bool inherit, uint options);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetHandleInformation(IntPtr handle, uint mask, uint flags);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool QueryInformationJobObject(IntPtr job, int kind, out Usage data, int size, IntPtr written);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool QueryInformationJobObject(IntPtr job, int kind, IntPtr data, int size, IntPtr written);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool TerminateJobObject(IntPtr job, uint code);
  [DllImport("kernel32.dll", SetLastError = true)] static extern uint ResumeThread(IntPtr thread);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);

  [StructLayout(LayoutKind.Sequential)]
  public struct Usage {
    public long UserTime, KernelTime, PeriodUserTime, PeriodKernelTime;
    public uint PageFaults, Total, Active, Terminated;
    public long CpuTime { get { return UserTime + KernelTime; } }
  }

  IntPtr job;
  readonly bool killOnClose;
  ProcessInfo child;
  public int Pid { get { return child.pid; } }
  void SetJobLimits(uint flags, ulong memoryBytes = 0) {
    var limits = new JobLimits { flags = flags };
    if (memoryBytes != 0) {
      limits.flags |= 0x200; // JOB_OBJECT_LIMIT_JOB_MEMORY (total commit for the process tree)
      limits.jobMemory = new UIntPtr(memoryBytes);
    }
    if (!SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf(typeof(JobLimits)))) throw new Win32Exception();
  }
  public RunnerStep(string command, string cwd, string output, string error) : this(command, cwd, output, error, null) { }
  public RunnerStep(string command, string cwd, string output, string error, string name) : this(command, cwd, output, error, name, 0) { }
  public RunnerStep(string command, string cwd, string output, string error, string name, ulong memoryBytes) {
    killOnClose = !String.IsNullOrEmpty(name) || memoryBytes != 0;
    job = CreateJobObject(IntPtr.Zero, name);
    int createError = Marshal.GetLastWin32Error();
    if (job == IntPtr.Zero) throw new Win32Exception(createError);
    try {
      if (!String.IsNullOrEmpty(name) && createError == 183) throw new InvalidOperationException("Agent job already exists");
      SetJobLimits(0x2000, memoryBytes); // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
      IntPtr bytes = IntPtr.Zero;
      InitializeProcThreadAttributeList(IntPtr.Zero, 2, 0, ref bytes);
      IntPtr attributes = Marshal.AllocHGlobal(bytes);
      IntPtr jobList = Marshal.AllocHGlobal(IntPtr.Size);
      try {
        if (!InitializeProcThreadAttributeList(attributes, 2, 0, ref bytes)) throw new Win32Exception();
        try {
          Marshal.WriteIntPtr(jobList, job);
          // PROC_THREAD_ATTRIBUTE_JOB_LIST attaches the job atomically at creation.
          // UpdateProcThreadAttribute retains the pointer to jobList until creation.
          if (!SetJobAttribute(attributes, jobList)) throw new Win32Exception();
          using (var stdout = new FileStream(output, FileMode.CreateNew, FileAccess.Write, FileShare.ReadWrite))
          using (var stderr = new FileStream(error, FileMode.CreateNew, FileAccess.Write, FileShare.ReadWrite)) {
            var startup = new StartupInfo { size = Marshal.SizeOf(typeof(StartupInfo)), attributes = attributes, flags = 0x100,
              output = stdout.SafeFileHandle.DangerousGetHandle(), error = stderr.SafeFileHandle.DangerousGetHandle() };
            if (!SetHandleInformation(startup.output, 1, 1) || !SetHandleInformation(startup.error, 1, 1))
              throw new Win32Exception();
            // A caller may have no stdin.
            IntPtr self = GetCurrentProcess();
            DuplicateHandle(self, GetStdHandle(-10), self, out startup.input, 0, true, 2);
            IntPtr handles = IntPtr.Zero;
            try {
              // A surviving descendant must not keep the watchdog's output pipes open.
              int count = startup.input == IntPtr.Zero ? 2 : 3;
              handles = Marshal.AllocHGlobal(count * IntPtr.Size);
              Marshal.WriteIntPtr(handles, 0, startup.output);
              Marshal.WriteIntPtr(handles, IntPtr.Size, startup.error);
              if (count == 3) Marshal.WriteIntPtr(handles, 2 * IntPtr.Size, startup.input);
              // PROC_THREAD_ATTRIBUTE_HANDLE_LIST passes only the step's own streams.
              if (!UpdateProcThreadAttribute(attributes, 0, new IntPtr(0x20002), handles,
                  new IntPtr(count * IntPtr.Size), IntPtr.Zero, IntPtr.Zero)) throw new Win32Exception();
              const uint createSuspended = 0x4, extendedStartupInfo = 0x80000;
              const uint createNoWindow = 0x08000000;
              if (!CreateProcess(null, new StringBuilder(command), IntPtr.Zero, IntPtr.Zero, true,
                  createSuspended | extendedStartupInfo | (killOnClose ? createNoWindow : 0),
                  IntPtr.Zero, cwd, ref startup, out child)) throw new Win32Exception();
            } finally {
              if (handles != IntPtr.Zero) Marshal.FreeHGlobal(handles);
              if (startup.input != IntPtr.Zero) CloseHandle(startup.input);
            }
          }
        } finally { DeleteProcThreadAttributeList(attributes); }
      } finally { Marshal.FreeHGlobal(jobList); Marshal.FreeHGlobal(attributes); }
    } catch { Dispose(); throw; }
  }
  bool SetJobAttribute(IntPtr attributes, IntPtr jobList) {
    return UpdateProcThreadAttribute(attributes, 0, new IntPtr(0x2000D), jobList, new IntPtr(IntPtr.Size), IntPtr.Zero, IntPtr.Zero);
  }
  public void Resume() {
    if (ResumeThread(child.thread) == uint.MaxValue) throw new Win32Exception();
    if (!killOnClose) SetJobLimits(0);
  }
  RunnerStep(IntPtr handle) { job = handle; }
  public static RunnerStep OpenAgentJob(string name) {
    IntPtr handle = OpenJobObject(0xC, false, name); // JOB_OBJECT_QUERY | JOB_OBJECT_TERMINATE
    if (handle != IntPtr.Zero) return new RunnerStep(handle);
    int error = Marshal.GetLastWin32Error();
    if (error == 2) return null;
    throw new Win32Exception(error);
  }
  public Usage ReadUsage() {
    Usage usage;
    if (!QueryInformationJobObject(job, 1, out usage, Marshal.SizeOf(typeof(Usage)), IntPtr.Zero))
      throw new Win32Exception();
    return usage;
  }
  public long[] ActivePids() {
    // JOBOBJECT_BASIC_PROCESS_ID_LIST has two DWORD counts followed by pointer-sized PIDs.
    int capacity = 16;
    while (true) {
      int size = 8 + capacity * IntPtr.Size;
      IntPtr data = Marshal.AllocHGlobal(size);
      try {
        if (QueryInformationJobObject(job, 3, data, size, IntPtr.Zero)) {
          long[] pids = new long[Marshal.ReadInt32(data, 4)];
          for (int i = 0; i < pids.Length; i++) pids[i] = Marshal.ReadIntPtr(data, 8 + i * IntPtr.Size).ToInt64();
          return pids;
        }
        int error = Marshal.GetLastWin32Error();
        if (error != 234) throw new Win32Exception(error); // ERROR_MORE_DATA
        capacity = Math.Max(capacity * 2, Marshal.ReadInt32(data));
      } finally { Marshal.FreeHGlobal(data); }
    }
  }
  public void Kill() {
    if (!TerminateJobObject(job, 124)) throw new Win32Exception();
  }
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool member);
  public bool IsMember(IntPtr process) {
    bool member;
    if (!IsProcessInJob(process, job, out member)) throw new Win32Exception();
    return member;
  }
  public void Dispose() {
    if (job != IntPtr.Zero) { CloseHandle(job); job = IntPtr.Zero; }
    if (child.thread != IntPtr.Zero) { CloseHandle(child.thread); child.thread = IntPtr.Zero; }
    if (child.process != IntPtr.Zero) { CloseHandle(child.process); child.process = IntPtr.Zero; }
  }
}

public sealed class RunnerStepFiles : IDisposable {
  readonly FileSystemWatcher watcher;
  readonly string folder;
  int changes;
  public RunnerStepFiles(string output) {
    if (String.IsNullOrEmpty(output)) return;
    folder = Path.GetFullPath(output).TrimEnd('\\', '/') + Path.DirectorySeparatorChar;
    string parent = folder;
    while (!Directory.Exists(parent)) parent = Path.GetDirectoryName(parent.TrimEnd('\\', '/'));
    watcher = new FileSystemWatcher(parent) { IncludeSubdirectories = true, NotifyFilter = NotifyFilters.FileName };
    watcher.Created += Changed;
    watcher.Renamed += Changed;
    watcher.Error += (sender, e) => Interlocked.Increment(ref changes); // An overflow also means file activity.
    watcher.EnableRaisingEvents = true;
  }
  void Changed(object sender, FileSystemEventArgs e) {
    if (e.FullPath.StartsWith(folder, StringComparison.OrdinalIgnoreCase)) Interlocked.Increment(ref changes);
  }
  public int Changes { get { return Volatile.Read(ref changes); } }
  public void Dispose() { if (watcher != null) watcher.Dispose(); }
}

public sealed class RunnerStepOutput : IDisposable {
  static readonly Regex joltFatal = new Regex("Jolt Physics job system exceeded", RegexOptions.IgnoreCase);
  static readonly Regex godotFatal = new Regex(@"^\s*(?:\x1b\[[0-9;]*m)*(?:SCRIPT ERROR|(?:ERROR:\s*)?Parse Error):");
  readonly bool godotProof;
  readonly Regex extraFatal;
  readonly FileStream source;
  readonly Stream target;
  readonly byte[] bytes = new byte[65536];
  readonly char[] chars = new char[65536];
  readonly Decoder decoder = Encoding.UTF8.GetDecoder();
  readonly StringBuilder line = new StringBuilder();
  bool lineStart = true;
  public string KnownFatal { get; private set; }
  public bool Pending { get { return source.Position < source.Length; } }
  public RunnerStepOutput(string path, bool stderr, bool godotProof, Regex extraFatal) {
    source = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
    target = stderr ? Console.OpenStandardError() : Console.OpenStandardOutput();
    this.godotProof = godotProof;
    this.extraFatal = extraFatal;
  }
  public bool Drain(bool scan) {
    int count = source.Read(bytes, 0, bytes.Length);
    if (count == 0) return false;
    target.Write(bytes, 0, count);
    target.Flush();
    if (!scan) return true;
    int length = decoder.GetChars(bytes, 0, count, chars, 0);
    for (int i = 0; i < length; i++) {
      if (chars[i] == '\n') {
        ScanFatal(line.ToString().Trim());
        line.Clear();
        lineStart = true;
      } else if (line.Length == 8192) {
        ScanFatal(line.ToString());
        line.Remove(0, 4096);
        lineStart = false;
        line.Append(chars[i]);
      } else line.Append(chars[i]);
    }
    ScanFatal(line.ToString());
    return true;
  }
  void ScanFatal(string text) {
    if (KnownFatal != null) return;
    var match = joltFatal.Match(text);
    if (!match.Success && godotProof && lineStart) match = godotFatal.Match(text);
    if (!match.Success && extraFatal != null) match = extraFatal.Match(text);
    if (match.Success) KnownFatal = match.Value;
  }
  public void Dispose() { source.Dispose(); }
}
'@
}
function Update-RunTree($Tree) {
  $parents = [RunnerProcessSnapshot]::Parents()
  do {
    $added = $false
    foreach ($childId in $parents.Keys) {
      $parentId = $parents[$childId]
      if ($Tree.ContainsKey($childId) -or -not $Tree.ContainsKey($parentId)) { continue }
      $parent = $Tree[$parentId]
      # A retained handle keeps the original process identity after exit. StartTime also rejects reused parent PIDs.
      try {
        $child = [Diagnostics.Process]::GetProcessById($childId)
        $null = $child.Handle
        if ($child.StartTime -lt $parent.StartTime) { $child.Dispose(); continue }
        if ($parent.HasExited -and $child.StartTime -gt $parent.ExitTime) { $child.Dispose(); continue }
        $Tree[$childId] = $child; $added = $true
      } catch [ArgumentException] { } # The child already exited between snapshot and open.
    }
  } while ($added)
}
function Test-TreeCpuProgress($Tree, $CpuTicks, [long]$MinDeltaTicks = 0) {
  $delta = [long]0
  foreach ($child in $Tree.Values) {
    try {
      # Keep per-process totals. A child exiting must not hide another child's work by lowering a tree-wide sum.
      $ticks = $child.TotalProcessorTime.Ticks
      $prev = if ($CpuTicks.ContainsKey($child.Id)) { [long]$CpuTicks[$child.Id] } else { [long]0 }
      if ($ticks -gt $prev) { $delta += ($ticks - $prev) }
      $CpuTicks[$child.Id] = $ticks
    } catch [InvalidOperationException] { }
      catch [ComponentModel.Win32Exception] { }
  }
  if ($MinDeltaTicks -gt 0) { return $delta -ge $MinDeltaTicks }
  return $delta -gt 0
}
function Test-AgentCompleted($CompleteFile, $Logs, [DateTime]$LaunchUtc) {
  if (-not $CompleteFile -or -not (Test-Path -LiteralPath $CompleteFile -PathType Leaf)) { return $false }
  $cf = Get-Item -LiteralPath $CompleteFile -ErrorAction SilentlyContinue
  if (-not $cf -or $cf.Length -le 0 -or $cf.LastWriteTimeUtc -lt $LaunchUtc.AddSeconds(-1)) { return $false }
  $primary = @($Logs | Where-Object { $_ } | Select-Object -First 1)
  if (-not $primary.Count -or -not (Test-Path -LiteralPath $primary[0] -PathType Leaf)) { return $false }
  $tail = @(Get-Content -LiteralPath $primary[0] -Tail 40 -ErrorAction SilentlyContinue)
  if (-not $tail.Count) { return $false }
  $tokenLine = -1
  for ($i = $tail.Count - 1; $i -ge 0; $i--) {
    if ($tail[$i].Trim() -ceq 'tokens used' -and ($i + 1) -lt $tail.Count -and $tail[$i + 1].Trim() -cmatch '^[0-9][0-9,]*$') {
      $tokenLine = $i
      break
    }
  }
  if ($tokenLine -lt 0) { return $false }
  for ($j = $tokenLine + 1; $j -lt $tail.Count; $j++) {
    if ($tail[$j].Trim() -ceq 'exec') { return $false }
  }
  return $true
}
function Write-KillLog($Log, $Line) {
  Write-Output "run_timeout: $Line"
  try { "$(Get-Date -Format s) $Line" | Out-File -LiteralPath $Log -Append -Encoding utf8 }
  catch { Write-Output "run_timeout: could not append kill log: $($_.Exception.Message)" }
}
function Stop-RunTree($Process, $Tree, $Log) {
  Update-RunTree $Tree
  $ea = $ErrorActionPreference
  $killer = 'taskkill.exe'
  if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_TASKKILL) { $killer = $env:PC_TEST_TASKKILL }
  try {
    $ErrorActionPreference = 'Continue'
    $reply = @(& $killer /PID $Process.Id /T /F 2>&1)
    $code = $LASTEXITCODE
  } finally { $ErrorActionPreference = $ea }
  Write-KillLog $Log "taskkill PID $($Process.Id) exit ${code}: $($reply -join ' ')"
  $deadline = [DateTime]::UtcNow.AddSeconds(15)
  $simulateFailedKill = $env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_FAIL_KILL -eq '1' -and $code -ne 0
  do {
    # Discover children before stopping their parents, and repeat in case one spawned during taskkill.
    Update-RunTree $Tree
    $live = @($Tree.Values | Where-Object { -not $_.HasExited } | Sort-Object StartTime -Descending)
    foreach ($child in $live) {
      if ($simulateFailedKill) { continue }
      try { $child.Kill() }
      catch { if (-not $child.HasExited) { Write-KillLog $Log "handle kill PID $($child.Id) failed: $($_.Exception.Message)" } }
    }
    foreach ($child in $live) { $null = $child.WaitForExit(100) }
    Update-RunTree $Tree
    $live = @($Tree.Values | Where-Object { -not $_.HasExited })
    if (-not $live.Count) {
      Write-KillLog $Log "kill verified: all $($Tree.Count) processes gone (PIDs $((@($Tree.Keys) | Sort-Object) -join ', '))"
      return
    }
  } while (-not $simulateFailedKill -and [DateTime]::UtcNow -lt $deadline)
  $failure = "KILL FAILED: surviving PIDs $(($live | ForEach-Object { $_.Id }) -join ', '); checkout kept"
  Write-KillLog $Log $failure
  throw $failure
}
function Get-GpuProcessIdentity($Process) {
  return @{ pid = $Process.Id; startTime = [string]$Process.StartTime.ToFileTimeUtc(); exe = $Process.ProcessName.ToLowerInvariant() }
}
function Update-GpuClaim($Action, $Processes) {
  $identities = @($Processes | ForEach-Object {
    try { Get-GpuProcessIdentity $_ }
    catch { if (-not $_.HasExited) { throw } }
  })
  if (-not $identities.Count) { throw "GPU: no live process identities for $Action" }
  ConvertTo-Json -InputObject $identities -Compress | & $gpuNode $gpuHelper $Action $gpuRoot $gpuToken
  if ($LASTEXITCODE -ne 0) { throw "GPU: could not $Action claim $gpuToken" }
}
function Get-StepLimit($Value, $Default, $Name) {
  $number = $Default
  if ($Value -and ($Value -notmatch '^\d+$' -or -not [int]::TryParse($Value, [ref]$number) -or $number -lt 1)) {
    throw "$Name must be a positive number of seconds"
  }
  return $number
}
function Initialize-ExecutionState {
  if ('RunnerExecutionState' -as [type]) { return }
  Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public static class RunnerExecutionState {
  [DllImport("kernel32.dll")]
  public static extern uint SetThreadExecutionState(uint flags);
}
'@
}
function Stop-StepTree($Job, $Log, $Step) {
  $simulateFailedKill = $false
  if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_FAIL_KILL -eq '1' -and $env:PC_TEST_TASKKILL) {
    $null = & $env:PC_TEST_TASKKILL
    $simulateFailedKill = $LASTEXITCODE -ne 0
  }
  if (-not $simulateFailedKill) {
    try { $Job.Kill() }
    catch { Write-KillLog $Log "$Step job kill error: $($_.Exception.Message)" }
  }
  $clock = [Diagnostics.Stopwatch]::StartNew()
  do {
    $usage = $Job.ReadUsage()
    if (-not $usage.Active) {
      Write-KillLog $Log "$Step kill verified: all $($usage.Total) processes gone (root PID $($Job.Pid))"
      Set-StepRec treeEmpty ($true)
      return
    }
    if ($simulateFailedKill) { break }
    Start-Sleep -Milliseconds 50
  } while ($clock.Elapsed.TotalSeconds -lt 15)
  $survivors = ($Job.ActivePids() | Sort-Object) -join ', '
  Set-StepRec treeEmpty ($false)
  throw "KILL FAILED: surviving PIDs $survivors for $Step"
}
function Protect-GpuStepClaim($Job, $Log) {
  # Keep the watchdog (and claim) alive until empty or the survivors are on record.
  while ($true) {
    $processes = @()
    try {
      if (-not $Job.ReadUsage().Active) { Set-StepRec treeEmpty ($true); return }
      foreach ($id in $Job.ActivePids()) {
        try { $child = [Diagnostics.Process]::GetProcessById([int]$id) }
        catch [ArgumentException] { continue }
        $processes += $child
      }
      $survivors = @($processes | Where-Object { -not $_.HasExited -and $Job.IsMember($_.Handle) })
      if ($survivors.Count) {
        Set-StepRec treeEmpty ($false)
        Update-GpuClaim orphan $survivors
        Write-KillLog $Log "GPU: retaining claim $gpuToken as orphaned_child for PIDs $($survivors.Id -join ', ')"
        return
      }
    } catch {
      Write-KillLog $Log "GPU: could not record surviving processes; claim $gpuToken held: $($_.Exception.Message)"
    } finally {
      foreach ($child in $processes) { $child.Dispose() }
    }
    Start-Sleep -Seconds 1
  }
}
function Copy-GodotExportTemplates($Profile, $Templates) {
  $destination = Join-Path $Profile ('Godot\export_templates\' + (Split-Path -Leaf $Templates))
  $null = New-Item -ItemType Directory -Path $destination -Force
  foreach ($name in @('windows_release_x86_64.exe', 'windows_release_x86_64_console.exe')) {
    Copy-Item -LiteralPath (Join-Path $Templates $name) -Destination $destination
  }
}
function Test-GodotExecutable($Target) {
  if ([IO.Path]::GetFileName($Target) -match '^(Godot|Voidsworn)(.*\.exe)?$') { return $true }
  # A caller can override the engine path and rename the Windows executable.
  $app = Get-Command -Name $Target -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  return ($app -and $app.FileVersionInfo.FileDescription -like 'Godot Engine*')
}
function New-GodotProfile($Target, $Arguments) {
  # PC_STEP_PROFILE_ANY=1 (the PC daemon, issue 1662): every target gets the throwaway profile, Blender too.
  if (-not $script:profileAny -and -not (Test-GodotExecutable $Target)) { return }
  # Warm-cache and capture jobs can supply their own profile. Never accept Ryan's roaming profile for a job.
  $playerAppData = [Environment]::GetFolderPath('ApplicationData')
  if ($playerAppData) {
    $playerAppData = [IO.Path]::GetFullPath($playerAppData).TrimEnd('\','/')
    $player = (Join-Path $playerAppData 'Godot\app_userdata\Voidsworn').TrimEnd('\','/')
    foreach ($match in [regex]::Matches($Arguments, '(?:^|\s)"?--log-file"?\s+(?:"([^"]+)"|(\S+))')) {
      $name = if ($match.Groups[1].Success) { $match.Groups[1].Value } else { $match.Groups[2].Value }
      if (-not [IO.Path]::IsPathRooted($name)) { continue }
      $full = [IO.Path]::GetFullPath($name)
      if ($full -eq $player -or $full.StartsWith("$player\", [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Godot log path points into the player profile; step not started'
      }
    }
  }
  if ($env:PC_REAL_PROFILE -ceq '1' -and $env:APPDATA -and $playerAppData) {
    $supplied = [IO.Path]::GetFullPath($env:APPDATA).TrimEnd('\','/')
    $dir = Get-Item -LiteralPath $supplied -Force -ErrorAction SilentlyContinue
    if ($dir -is [IO.DirectoryInfo] -and $supplied -ne $playerAppData) {
      $plain = $true
      for ($ancestor = $dir; $ancestor; $ancestor = $ancestor.Parent) {
        if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) { $plain = $false; break }
      }
      if ($plain) { return }
    }
  }
  $scratch = $env:PC_RUN_SCRATCH
  if ($scratch) {
    $owner = Join-Path $scratch '.voidsworn-run-owner'
    if ([IO.File]::ReadAllText($owner) -cnotmatch '\A[0-9a-f]{32}\z') {
      throw "Invalid runner scratch ownership token: $owner"
    }
  } else {
    # Standalone queue jobs use the same owned scratch format as the agent runners.
    $scratch = Join-Path (Get-ScratchParent) ("voidsworn-run-" + [Guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $scratch
    [IO.File]::WriteAllText((Join-Path $scratch '.voidsworn-run-owner'), [Guid]::NewGuid().ToString('N'))
    $script:createdScratch = $scratch
  }
  $profile = Join-Path $scratch ("godot-profile-" + [Guid]::NewGuid().ToString('N'))
  $null = New-Item -ItemType Directory -Path $profile
  $script:createdProfile = $profile
  Set-StepRec profile ($profile)
  if ($env:PC_GODOT_EXPORT_TEMPLATES -and $Arguments -match '(?:^|\s)--export-release\s') {
    # Exporting needs these shared tools, but does not need the player's user data.
    Copy-GodotExportTemplates $profile $env:PC_GODOT_EXPORT_TEMPLATES
  } elseif ($env:APPDATA -and $Arguments -match '(?:^|\s)--export-release\s') {
    # A wrapped export inside an agent run must also see the templates staged in the agent's profile.
    Copy-InstalledGodotExportTemplates $profile $env:APPDATA
  }
  return $profile
}
function Copy-InstalledGodotExportTemplates($Profile, $AppData) {
  $root = Join-Path $AppData 'Godot\export_templates'
  if (-not (Test-Path -LiteralPath $root -PathType Container)) { return }
  foreach ($version in (Get-ChildItem -LiteralPath $root -Directory)) {
    if ((Test-Path -LiteralPath (Join-Path $version.FullName 'windows_release_x86_64.exe') -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $version.FullName 'windows_release_x86_64_console.exe') -PathType Leaf)) {
      Copy-GodotExportTemplates $Profile $version.FullName
    }
  }
}
function Get-ScratchParent {
  # PC_STEP_SCRATCH_PARENT (the PC daemon, issue 1662): the profile and child logs live in a plain folder the caller
  # owns inside its held slot, never in TEMP. It must already exist.
  if (-not $script:scratchParent) { return [IO.Path]::GetTempPath() }
  $item = Get-Item -LiteralPath $script:scratchParent -Force -ErrorAction SilentlyContinue
  if (-not ($item -is [IO.DirectoryInfo]) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "PC_STEP_SCRATCH_PARENT is not a plain folder: $($script:scratchParent)"
  }
  return $item.FullName
}
function Remove-LinkSafeTree($dir) {
  # Delete a folder this launch made without ever following a link: links go as links, then files, then folders.
  $item = Get-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
  if (-not $item) { return }
  if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { [IO.Directory]::Delete($item.FullName, $false); return }
  $dirs = New-Object 'Collections.Generic.List[string]'
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  $pending.Push($item)
  while ($pending.Count) {
    $next = $pending.Pop(); $dirs.Add($next.FullName)
    foreach ($entry in @($next.EnumerateFileSystemInfos())) {
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        if ($entry -is [IO.DirectoryInfo]) { [IO.Directory]::Delete($entry.FullName, $false) } else { [IO.File]::Delete($entry.FullName) }
      } elseif ($entry -is [IO.DirectoryInfo]) { $pending.Push($entry) }
      else { $entry.Attributes = [IO.FileAttributes]::Normal; [IO.File]::Delete($entry.FullName) }
    }
  }
  for ($i = $dirs.Count - 1; $i -ge 0; $i--) { [IO.Directory]::Delete($dirs[$i], $false) }
}
function Test-CleanupPaused {
  # The same pause line runner_common.ps1 Cleanup-Paused reads. Tests point PC_CLEANUP_PAUSE_FILE at a fixture.
  $flag = if ($env:PC_RUNNER_TEST -ceq '1' -and $env:PC_CLEANUP_PAUSE_FILE) { $env:PC_CLEANUP_PAUSE_FILE }
    elseif ($env:USERPROFILE) { Join-Path $env:USERPROFILE 'Downloads\voidsworn_test\gpu_go.txt' } else { $null }
  if (-not $flag -or -not (Test-Path -LiteralPath $flag -PathType Leaf)) { return $false }
  return [string](Get-Content -LiteralPath $flag -TotalCount 1) -match '^GPU not cleared: paused by the Board\b'
}
function Remove-CreatedProfile {
  # Issue 1180 (Board, Nov 20): a throwaway Godot profile is removed once its process tree has ended, with the
  # voidsworn-run folder when this launch made that too. Only what this launch created; PC_KEEP_GODOT_PROFILE=1 keeps it
  # (a two-launch gate or a warm-cache bench). A failed removal is logged and left for the janitor.
  if (-not $script:createdProfile -or $env:PC_KEEP_GODOT_PROFILE -ceq '1') { return }
  try {
    # The Board's PC pause removes nothing (RULEBOOK 3.11); the janitor takes the profile on a later pass.
    if (Test-CleanupPaused) { throw 'PC pause is active' }
    Remove-LinkSafeTree $script:createdProfile
    if ($script:createdScratch) {
      [IO.File]::Delete((Join-Path $script:createdScratch '.voidsworn-run-owner'))
      [IO.Directory]::Delete($script:createdScratch, $false)
    }
    Set-StepRec profileRemoved ($true)
    Write-Output "run_timeout: Godot profile removed: $($script:createdProfile)"
  } catch { Write-Output "run_timeout: Godot profile kept for the janitor ($($script:createdProfile)): $($_.Exception.Message)" }
  $script:createdProfile = $null; $script:createdScratch = $null
}
function Start-WithGodotProfile($Profile, [scriptblock]$Start) {
  if (-not $Profile) { return (& $Start) }
  $set = @{ APPDATA = $Profile; LOCALAPPDATA = $Profile; XDG_DATA_HOME = $Profile }
  if ($script:profileAny) {
    # Blender reads these before APPDATA; all of them point into the throwaway profile (issue 1662, Astra finding A).
    foreach ($n in @('RESOURCES', 'CONFIG', 'SCRIPTS', 'DATAFILES', 'EXTENSIONS')) {
      $set["BLENDER_USER_$n"] = Join-Path $Profile ('blender\' + $n.ToLowerInvariant())
    }
  }
  $saved = @{}
  foreach ($k in $set.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k) }
  try {
    foreach ($k in $set.Keys) { [Environment]::SetEnvironmentVariable($k, $set[$k]) }
    & $Start
  } finally {
    foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
  }
}
function Set-StepRec($Key, $Value) {
  # The step record exists only in a normal (not -LibraryOnly) run; library callers keep their own variables untouched.
  if ($null -ne $script:pcStepRec) { $script:pcStepRec[$Key] = $Value }
}
function Get-GodotReimportCount($path) {
  # Count the editor's per-file rows. The task header repeats, its step count is not the number of files, and
  # scene/texture subtasks and the progress bookends are not additional files.
  $count = 0
  foreach ($line in [IO.File]::ReadLines($path)) {
    if ($line -notmatch 'reimport') { continue }
    if (($line -replace '\x1b\[[0-9;]*m', '') -match '\breimport\s+\|\s+.+\.[a-z0-9_]+\s*$') { $count++ }
  }
  return $count
}
function Write-JobStepEvidence($line) {
  if (-not $jobStatus) { return }
  try { [IO.File]::AppendAllText($jobStatus, "[$([DateTime]::UtcNow.ToString('o'))] $line`r`n") }
  catch { Write-Output "run_timeout: status line not written: $($_.Exception.Message)" }
}

function Get-GodotImportProject($arguments) {
  $engineArgs = ($arguments -split '(?:^|\s)--(?:\s|$)', 2)[0]
  if ($engineArgs -notmatch '(?:^|\s)--import(?:\s|$)') { return }
  $path = if ($engineArgs -match '(?:^|\s)--path(?:\s+|=)(?:"([^"]+)"|([^\s"]+))') {
    if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
  } else { (Get-Location).Path }
  try { return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($path).TrimEnd('\', '/') }
  catch { return } # Leave invalid paths to Godot's own argument handling.
}

function Get-GpuSlotImportProject($arguments, $root) {
  $project = Get-GodotImportProject $arguments
  $slots = [regex]::Escape((Join-Path $root 'slots'))
  if ($project -match ('\A' + $slots + '[\\/]slot_gpu_[0-9]+[\\/]repo[\\/]godot\z')) {
    return $project
  }
}

function Get-AttemptImportProject($arguments, $root, $attempt) {
  if (-not $attempt) { return }
  $project = Get-GodotImportProject $arguments
  if (-not $project) { return }
  try {
    $rootFull = [IO.Path]::GetFullPath($root).TrimEnd('\', '/')
    $attemptFull = [IO.Path]::GetFullPath($attempt).TrimEnd('\', '/')
  } catch { return }
  $sep = [IO.Path]::DirectorySeparatorChar
  if (-not $attemptFull.StartsWith($rootFull + $sep, [StringComparison]::OrdinalIgnoreCase)) { return }
  $rel = $attemptFull.Substring($rootFull.Length + 1).Replace('\', '/')
  $attemptParts = $rel -split '/'
  if ($attemptParts.Count -ne 2 -or $attemptParts[0] -cnotmatch '\A[A-Za-z0-9_-]+\z' -or
      $attemptParts[0] -ieq 'slots' -or $attemptParts[1] -cnotmatch '\Aout_\d{8}_\d{6}_\d+\z') { return }
  $escAttempt = [regex]::Escape($attemptFull)
  if ($project -notmatch ('\A' + $escAttempt + '[\\/]([A-Za-z0-9_-]{1,40})[\\/]godot\z')) { return }
  if ((Test-Path -LiteralPath (Join-Path $attemptFull 'slot.txt')) -or
      (Test-Path -LiteralPath (Join-Path $attemptFull 'slots.txt'))) { return }
  if (-not (Test-Path -LiteralPath (Join-Path $attemptFull 'checkouts.txt') -PathType Leaf)) { return }
  return $project
}

function Get-SlotImportCeiling($seconds, $state) {
  # The Dec 4 full import was still progressing at 1800 s. Give both full and partial seeds the cold budget.
  if ($state -ceq 'warm import') { return $seconds }
  return [Math]::Max($seconds, 7200)
}

function Invoke-SlotImportPhase($phase) {
  if (-not $slotImportAttempt) { return }
  $head = Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1'
  if (-not [IO.File]::Exists($head)) { return }
  try { & $head $slotImportAction $slotImportAttempt $phase $slotImportProject $slotImportExe }
  catch { Write-KillLog $log "slot import ${phase}: $($_.Exception.Message)" }
}
function Write-StepRecord {
  # PC_STEP_RECORD (the PC daemon, issue 1662): the watchdog's own account of the step, separate from the child's
  # output, so a log line that quotes an old failure can never set a quarantine (Astra finding F). treeEmpty is true
  # only when the Job Object was seen empty (or the step never started); anything else means the tree is unproven.
  if (-not $script:pcStepRec.started -and $null -eq $script:pcStepRec.treeEmpty) { $script:pcStepRec.treeEmpty = $true }
  $tmp = $script:stepRecord + '.tmp'
  [IO.File]::WriteAllText($tmp, ($script:pcStepRec | ConvertTo-Json -Compress))
  if (Test-Path -LiteralPath $script:stepRecord) { [IO.File]::Replace($tmp, $script:stepRecord, $null) }
  else { [IO.File]::Move($tmp, $script:stepRecord) }
}
# Nov 1: a test job ran during Ryan's first Godot playtest and overwrote the game's log.
function Test-RyanPlaying {
  try {
    $ps = Get-CimInstance Win32_Process -Filter "Name LIKE 'Voidsworn%.exe' OR Name LIKE 'Godot%.exe'" -ErrorAction Stop
  } catch {
    Write-Warning "Cannot check game command lines, checking process names instead: $($_.Exception.Message)"
    # Without command lines a headless job is indistinguishable from play. Hold on either.
    try {
      foreach ($process in Get-Process -ErrorAction Stop) {
        if ($process.ProcessName -match '^(Voidsworn|Godot)') { return $true }
      }
      return $false
    } catch {
      Write-Warning "Cannot rule out an open game, waiting: $($_.Exception.Message)"
      return $true
    }
  }
  foreach ($q in $ps) {
    # Windows can retain an exited child as a process record with no threads and no command line.
    if ($q.ThreadCount -eq 0 -or $q.Name -like '*_console.exe') { continue }
    $cl = [string]$q.CommandLine
    $rest = [regex]::Replace($cl, '^\s*("[^"]*"|\S+)', '')
    $rest = [regex]::Replace($rest, '--path\s+("[^"]*"|\S+)', '')
    # play_godot_safe.bat plays with a renderer choice; that is still play (Astra run 4, item 6)
    $rest = [regex]::Replace($rest, '--rendering-(?:method|driver)\s+("[^"]*"|\S+)', '')
    if ($rest -notmatch '--?\w') { return $true }
  }
  return $false
}
if ($LibraryOnly) { return }
# godot-proof-settings: 1 (the batch callers check for this before relying on the proof settings)
# pc-step-settings: 1
# (the PC daemon checks for the line above before it launches anything: a watchdog without these settings is refused)
$script:pcStepRec = [ordered]@{ version = 1; exit = $null; reason = ''; failure_kind = ''; started = $false; treeEmpty = $null; gated = ''; profile = ''; profileRemoved = $false }
# Opt-in step settings of the PC daemon (issue 1662). Read once here and cleared before the child starts, so a nested
# tmo.bat inside the job never inherits them. Unset, the watchdog behaves exactly as before.
$script:stepRecord = $env:PC_STEP_RECORD
$waitTree = $env:PC_STEP_WAIT_TREE -ceq '1'
$script:scratchParent = $env:PC_STEP_SCRATCH_PARENT
$script:profileAny = $env:PC_STEP_PROFILE_ANY -ceq '1'
$gateJs = $env:PC_STEP_GATE_JS; $gateArg = $env:PC_STEP_GATE_ARG
foreach ($n in @('PC_STEP_RECORD', 'PC_STEP_WAIT_TREE', 'PC_STEP_SCRATCH_PARENT', 'PC_STEP_PROFILE_ANY', 'PC_STEP_GATE_JS', 'PC_STEP_GATE_ARG')) {
  [Environment]::SetEnvironmentVariable($n, $null)
}
$raw = $env:TMO_ARGS
if (-not $raw) { Write-Output 'usage: tmo.bat <seconds> <exe> [args ...]'; exit 125 }
$m = [regex]::Match($raw, '^\s*(\d+)\s+("([^"]+)"|(\S+))\s*(.*)$')
if (-not $m.Success) { Write-Output "run_timeout: cannot read the command line: $raw"; exit 125 }
$Seconds = [int]$m.Groups[1].Value
$Exe = if ($m.Groups[3].Success) { $m.Groups[3].Value } else { $m.Groups[4].Value }
$argLine = $m.Groups[5].Value
$root = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
$logDir = Join-Path $root 'queue\logs'
if (-not (Test-Path -LiteralPath $logDir -PathType Container)) { $logDir = $env:TEMP }
$log = Join-Path $logDir 'timeouts.log'
if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_TIMEOUT_LOG) { $log = $env:PC_TEST_TIMEOUT_LOG }
$watch = $env:TMO_REPO -and $env:TMO_OUT -and $env:TMO_LOG
$requireGodotProof = $env:TMO_GODOT_PROOF -ceq '1'
$expected = @($env:TMO_EXPECT -split ';' | Where-Object { $_ })
if ($watch -and ($requireGodotProof -or $expected.Count)) {
  Write-Output 'run_timeout: proof settings need a single step; clear TMO_REPO, TMO_OUT and TMO_LOG'
  exit 125
}
$watchRepo = $env:TMO_REPO; $watchOut = $env:TMO_OUT
$stall = 30.0
if ($watch -and $env:STALL_MIN) { $stall = [double]::Parse($env:STALL_MIN, [Globalization.CultureInfo]::InvariantCulture) }
if ($Seconds -le 0 -or $stall -le 0 -or [double]::IsNaN($stall) -or [double]::IsInfinity($stall)) { throw 'ceiling and STALL_MIN must be positive' }
$logs = @($env:TMO_LOG, $env:TMO_ERR_LOG) | Where-Object { $_ }
$completeFile = if ($watch) { [string]$env:TMO_COMPLETE_FILE } else { '' }
$exitGrace = 30.0
if ($watch -and $env:TMO_EXIT_GRACE_S) { $exitGrace = [double]::Parse($env:TMO_EXIT_GRACE_S, [Globalization.CultureInfo]::InvariantCulture) }
if ($watch) {
  $before = Get-RunProgress $watchRepo $logs
  $base = $before.Head
  $bp = Join-Path $watchOut 'base_commit.txt'
  if (Test-Path -LiteralPath $bp) { $base = [IO.File]::ReadAllText($bp).Trim() }
} else {
  $stepName = $env:TMO_STEP
  if (-not $stepName) { $stepName = [IO.Path]::GetFileName($Exe) }
  $stepOut = $env:TMO_STEP_OUT
  if (-not $stepOut -and $argLine -match '(?:^|\s)--out(?:\s+|=)(?:"([^"]+)"|(\S+))') {
    $stepOut = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
  }
  $idleDefault = if ([IO.Path]::GetFileName($Exe) -match '^(Godot|Voidsworn)') { 300 } else { 600 }
  $idleSeconds = Get-StepLimit $env:TMO_IDLE_S $idleDefault 'TMO_IDLE_S'
  if ($env:PC_RUNNER_TEST -ne '1') { $idleSeconds = [Math]::Max($idleDefault, $idleSeconds) }
  $extraFatal = $null
  if ($env:TMO_FATAL_PATTERN) {
    $extraFatal = [regex]::new($env:TMO_FATAL_PATTERN, [Text.RegularExpressions.RegexOptions]::IgnoreCase,
      [TimeSpan]::FromMilliseconds(250))
  }
}
# Wait while Ryan is playing: the game is Voidsworn.exe or a windowed Godot started with no job arguments
# (play_godot.bat passes none; every job passes --headless, --script, --bot or similar).
$playWait = [Diagnostics.Stopwatch]::StartNew(); $said = $false
# Codex jobs are light (one model session, small node scripts) and do not touch the game's log: they run during play.
$noWait = ($Exe -match 'codex(\.cmd|\.exe)?$') -or ($env:PC_RUNNER_TEST -eq '1')
# This private upload sends a small, finished timing file and never touches the game.
if ($Exe -match '(?i)powershell\.exe$' -and $argLine -match '(?i)[\\/]relay_push\.ps1"?\s+board_logs\s+.+\s+timing\s*$') { $noWait = $true }
# The isolated capture probe only reads resource metadata (and repairs its checkout). It never opens the game.
if ($argLine -match '(?:^|\s)--headless\s' -and
    $argLine -match '(?:^|\s)--script\s+(?:"[^"\r\n]*[\\/]capture_hulls\.gd"|[^\s"]*[\\/]capture_hulls\.gd)(?:\s|$)') { $noWait = $true }
# R293: acquire only around the GPU command, never the whole model session.
# A due timing window drains live GPU steps and holds new shared steps.
$gpuHelper = Join-Path $PSScriptRoot 'gpu_slots.js'
$gpuNode = 'node.exe'
$bundledNode = Join-Path $root 'node\node.exe'
if (Test-Path -LiteralPath $bundledNode) { $gpuNode = $bundledNode }
$gpuRoot = $root
if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_GPU_ROOT) { $gpuRoot = $env:PC_TEST_GPU_ROOT }
$gpuToken = ''
$retainGpuClaim = $false
$displayReported = $false
$jobStatus = if (-not $watch -and $env:JW_ST -and [IO.File]::Exists($env:JW_ST)) { $env:JW_ST }
$jobGpu = 'unknown'; $jobBooking = 'no'; $reimported = ''
$OutputEncoding = New-Object Text.UTF8Encoding($false)
$timingLibrary = Join-Path $PSScriptRoot 'runner_common.ps1'
if ($env:PC_RUN_TIMING_FILE -and (Test-Path -LiteralPath $timingLibrary -PathType Leaf)) {
  . $timingLibrary timing-library
  $knownStep = if ($watch) { 'agent command' }
               elseif ($stepName -cin @('scratch handoff','review picture relay','smoke text lint','smoke parity','smoke Godot','smoke Node')) { $stepName }
               else { 'watchdog command' }
  $watchdogSpan = Start-RunnerTiming $knownStep
}
try {
try {
while ((-not $noWait) -and (Test-RyanPlaying)) {
  if (-not $said -and $watchdogSpan) { $playSpan = Start-RunnerTiming 'game open' 'wait' }
  if ($playWait.Elapsed.TotalHours -ge 8) {
    Write-KillLog $log "game-open wait expired after 8 hours; command was not started: $Exe"
    Set-StepRec exit (124); Set-StepRec reason ('game-open wait expired'); Set-StepRec failure_kind ('game_open_timeout')
    exit 124
  }
  if (-not $said) { Write-KillLog $log "game is open, waiting up to 8 hours: $Exe"; $said = $true }
  Start-Sleep -Seconds 20
}
} finally { if ($playSpan) { Stop-RunnerTiming $playSpan } }
if ($said) { Write-KillLog $log "game closed after $([int]$playWait.Elapsed.TotalMinutes) min: $Exe" }
$classify = @{ exe = $Exe; args = $argLine; cwd = (Get-Location).Path; requested = [string]$env:PC_GPU_MODE
  weight = [string]$env:PC_GPU_WEIGHT; issue = [string]$env:PC_GPU_ISSUE; jobDir = [string]$env:JOB_DIR } | ConvertTo-Json -Compress
$gpuClass = ($classify | & $gpuNode $gpuHelper classify) -join ''
if ($LASTEXITCODE -ne 0) { throw 'GPU command classification failed' }
$gpuClass = $gpuClass | ConvertFrom-Json
$gpuMode = $gpuClass.mode
$jobGpu = if ($gpuMode) { $gpuMode } else { 'none' }
# A multi-step caller must say which step ends its checkout use. Never infer it from an idle GPU.
$lastWarmAttempt = if ($gpuMode -and $env:PC_GPU_LAST_STEP -eq '1') {
  if ($env:TMO_SLOT_ATTEMPT) { $env:TMO_SLOT_ATTEMPT } else { $env:OJ_OUT }
}
$env:PC_GPU_LAST_STEP = ''
$slotImportProject = $null
$slotImportAction = 'slotimport'
$checkpointImport = $false
$sharedImport = $null
if (-not $watch -and ($requireGodotProof -or (Test-GodotExecutable $Exe))) {
  $slotRoot = if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_HELPER_VT) { $env:PC_TEST_HELPER_VT } else { $root }
  $slotImportAttempt = if ($env:TMO_SLOT_ATTEMPT) { $env:TMO_SLOT_ATTEMPT }
    elseif ($env:OJ_OUT) { $env:OJ_OUT } else { $env:CODEX_SLOT_ATTEMPT }
  $slotImportProject = Get-GpuSlotImportProject $argLine $slotRoot
  if (-not $slotImportProject -and $env:TMO_SHARED_IMPORT -cne '1') {
    $slotImportProject = Get-AttemptImportProject $argLine $slotRoot $slotImportAttempt
    if ($slotImportProject) { $slotImportAction = 'attemptimport' }
  }
  if ($slotImportProject) {
    $env:TMO_SLOT_ATTEMPT = ''
    $slotImportExe = if ((Test-Path -LiteralPath $Exe -PathType Leaf)) { (Get-Item -LiteralPath $Exe).FullName }
      else { (Get-Command -Name $Exe -CommandType Application | Select-Object -First 1 -ErrorAction Stop).Source }
    # Only the plain headless import is replayable. A step promising an output or using extra flags still runs.
    $checkpointImport = -not $gpuMode -and -not $expected.Count -and $env:PC_GPU_QUEUE_BATCH_SHA -and
      $argLine -match '\A\s*--headless\s+--path\s+(?:"[^"]+"|[^"\s]+)\s+--import\s*\z'
    $phase = if ($checkpointImport -and $env:PC_GPU_QUEUE_RESUME -eq '1') { 'resume' } else { 'begin' }
    $importState = Invoke-SlotImportPhase $phase | Select-Object -Last 1
    if ($phase -eq 'resume' -and $importState -ceq 'verified import checkpoint') {
      $reimported = ' reimported=0 checkpoint=verified'
      Write-JobStepEvidence "step $stepName start gpu=none (verified import checkpoint)"
      Write-Output "run_timeout: $stepName resumed from a verified import checkpoint"
      Set-StepRec exit (0); Set-StepRec reason ('verified import checkpoint')
      exit 0
    }
    if ($importState -cnotmatch '\A(?:warm import|cold import, seeded from slot_gpu_[0-9]+)\z') { $importState = 'cold import, full' }
    # Issue 4219 / Issue 4206: on a cold GPU slot import, also try to hardlink BPTC assets from the content-addressed
    # shared pool, so a slot without a warm peer can start from a warm shared seed instead of paying for a 58 minute
    # full --import. Assert-SharedImportScratch enforces the same strict safety checks as every other allowed checkout.
    if ($env:TMO_SHARED_IMPORT -ceq '1' -and $importState -ceq 'cold import, full') {
      # Issue 4219 Dec 20 cross-review: never assign $sharedImport here. The outer finally (line ~1368) and the
      # exit-0 Save-SharedGodotSeed call (line ~1191) both key on $sharedImport, and a read-only GPU seed must
      # not reach either: it has no exclusive lock to publish under, and its own lock was disposed in this
      # block's finally. Use a dedicated local so the outer branches stay disabled for the GPU seed.
      $gpuSeed = $null
      try {
        . (Join-Path $PSScriptRoot 'shared_godot_import.ps1')
        Assert-SharedImportScratch $slotImportProject $env:TEMP $gpuRoot
        $variant = $argLine -replace '(?:^|\s)--path(?:\s+|=)(?:"[^"\r\n]+"|[^\s"]+)', ''
        $gpuSeed = Open-SharedImport $gpuRoot $slotImportProject $slotImportExe $variant -ReadOnlySeed
        if ($null -ne $gpuSeed) {
          Import-SharedGodotSeed $gpuSeed -ReadOnlySeed
          Write-JobStepEvidence (Format-SharedImportEvidence $gpuSeed 'before_import')
          if ($gpuSeed.Assets -gt 0) {
            $importState = 'cold import, seeded from shared pool'
            $note = "shared Godot seed on GPU slot $($gpuSeed.Pin): $($gpuSeed.Assets) assets, $($gpuSeed.Linked) linked bytes"
            Write-Output $note
            Write-JobStepEvidence $note
          }
        }
      } catch {
        Write-Output "run_timeout: shared Godot seed skipped on GPU slot: $($_.Exception.Message)"
      } finally {
        if ($gpuSeed -and $gpuSeed.Lock) { $gpuSeed.Lock.Dispose() }
        $gpuSeed = $null
      }
    }
    $Seconds = Get-SlotImportCeiling $Seconds $importState
    $importNote = "step $stepName`: $importState (ceiling $Seconds s)"
    Write-JobStepEvidence $importNote
    Write-Output "run_timeout: $importNote"
  } elseif ($env:TMO_SHARED_IMPORT -ceq '1' -and ($project = Get-GodotImportProject $argLine)) {
    . (Join-Path $PSScriptRoot 'shared_godot_import.ps1')
    Assert-SharedImportScratch $project $env:TEMP $gpuRoot
    $engine = (Get-Item -LiteralPath $Exe -Force).FullName
    # Nonstandard import flags can change the engine's importer settings. Keep their results apart.
    $variant = $argLine -replace '(?:^|\s)--path(?:\s+|=)(?:"[^"\r\n]+"|[^\s"]+)', ''
    $sharedImport = Open-SharedImport $gpuRoot $project $engine $variant
    Import-SharedGodotSeed $sharedImport
    Write-JobStepEvidence (Format-SharedImportEvidence $sharedImport 'before_import')
    $note = "shared Godot import $($sharedImport.Pin): $($sharedImport.Assets) assets, $($sharedImport.Linked) linked bytes"
    Write-Output $note
    Write-JobStepEvidence $note
    $Seconds = Get-SlotImportCeiling $Seconds $(if ($sharedImport.Assets) { 'warm import' } else { 'cold import, full' })
  }
}
Write-JobStepEvidence "step $stepName start gpu=$jobGpu (watchdog)"
$renderDisk = $null
$env:PC_GPU_DISK_BYTES = ''
if ($gpuMode -and $env:TMO_SHARED_IMPORT -ceq '1' -and $env:TMO_SHARED_RENDER_OUT) {
  try {
    . (Join-Path $PSScriptRoot 'shared_godot_import.ps1')
    . (Join-Path $PSScriptRoot 'shared_godot_disk.ps1')
    $shape = $argLine -replace '(?:^|\s)--(?:path|out)(?:\s+|=)(?:"[^"\r\n]+"|[^\s"]+)', ''
    if ($env:LB_MOMENTS) { $shape = $shape.Replace($env:LB_MOMENTS, (Get-FileHash -LiteralPath $env:LB_MOMENTS).Hash) }
    $renderDisk = Open-SharedRenderDisk $gpuRoot $Exe $env:TMO_SHARED_RENDER_OUT $shape
    $env:PC_GPU_DISK_BYTES = $renderDisk.Demand
  } catch { Write-Output "run_timeout: no measured render disk demand, keeping the usual allowance: $($_.Exception.Message)" }
}
$soloMax = 0
if ($gpuMode -and $watch) { throw 'a GPU claim must wrap one step; clear TMO_REPO, TMO_OUT and TMO_LOG' }
# Without an override, the step ceiling also bounds its solo claim.
if ($gpuMode -eq 'solo' -and $env:PC_GPU_SOLO_MAX_S) {
  $soloMax = Get-StepLimit $env:PC_GPU_SOLO_MAX_S $Seconds 'PC_GPU_SOLO_MAX_S'
}
if ($gpuMode) {
  if (-not $gpuClass.label) {
    Write-Output 'GPU: set PC_GPU_ISSUE or JOB_DIR, or pass the script name for admission'
    Set-StepRec exit (125); Set-StepRec reason ('GPU admission: no label')
    exit 125
  }
  Write-Output "GPU: waiting for $gpuMode claim, weight $($gpuClass.weight) ($($gpuClass.label))"
  # Admission has its own clock in gpu_slots.js (PC_GPU_WAIT_SECONDS, default 300).
  # Read the helper's diagnostic even under Windows PowerShell's native stderr handling.
  $ea = $ErrorActionPreference
  if ($watchdogSpan) { $gpuSpan = Start-RunnerTiming 'GPU admission' 'wait' }
  try {
    $ErrorActionPreference = 'Continue'
    & $gpuNode $gpuHelper acquire $gpuRoot $gpuClass.label $PID $gpuMode $gpuClass.weight 2>&1 | ForEach-Object {
      $line = [string]$_
      if ($line -ceq 'WAIT' -or $line.StartsWith('WAIT behind ')) { Write-Host "GPU: still waiting for $gpuMode claim $($line.Substring(4).Trim())" }
      elseif ($line -cmatch '\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z') {
        $gpuToken = $line
        $claimTimer = [Diagnostics.Stopwatch]::StartNew()
      }
      else { Write-Output $line }
    }
    $admissionExit = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $ea
    if ($gpuSpan) { Stop-RunnerTiming $gpuSpan }
  }
  if ($admissionExit -ne 0 -or -not $gpuToken) {
    if ($admissionExit -eq 129) {
      Write-Output 'GPU: requeued on current tools; command was not started'
      Set-StepRec exit (129); Set-StepRec reason ('requeued on current tools')
      exit 129
    }
    Write-Output 'GPU: admission failed; command was not started'
    $kind = switch ($admissionExit) { 126 { 'gpu_wait_timeout' }; 127 { 'gpu_lock_timeout' } }
    if ($kind) {
      Set-StepRec failure_kind ($kind)
      # The outer Codex phase supplies a fresh scratch path for every attempt.
      if ($env:PC_CODEX_GPU_FAILURE) {
        try { [IO.File]::WriteAllText($env:PC_CODEX_GPU_FAILURE, $kind) }
        catch { Write-Warning "could not record GPU timeout: $($_.Exception.Message)" }
      }
      Set-StepRec exit ($admissionExit); Set-StepRec reason ($kind)
      exit $admissionExit
    }
    Set-StepRec exit (125); Set-StepRec reason ('GPU admission failed')
    exit 125
  }
  Write-Output "GPU: acquired $gpuMode claim $gpuToken"
  $jobBooking = 'held'
}
# PC_STEP_GATE_JS (the PC daemon, issue 1662, Astra findings 1 and 6): after the game-open wait and GPU admission, right
# before the start, the caller reads its approval, pause, hold and the game again. Anything but exit 0 means no start;
# the claim is released below like any other unstarted step.
if (-not $watch -and $gateJs) {
  $ea = $ErrorActionPreference
  try {
    $ErrorActionPreference = 'Continue'
    $gateText = (& $gpuNode $gateJs --recheck $gateArg 2>&1 | ForEach-Object { [string]$_ }) -join ' '
    $gateExit = $LASTEXITCODE
  } catch { $gateText = $_.Exception.Message; $gateExit = -1 }
  finally { $ErrorActionPreference = $ea }
  if ($gateExit -ne 0) {
    if (-not $gateText) { $gateText = "launch gate exit $gateExit" }
    Set-StepRec gated ($gateText); Set-StepRec exit (125); Set-StepRec reason ('launch gate said no')
    Write-Output "run_timeout: launch gate said no (exit $gateExit): $gateText"
    Write-KillLog $log "GATED $stepName ($Exe): $gateText"
    exit 125
  }
  Write-Output "run_timeout: launch gate passed: $gateText"
}
# A forced claim applies to this command only, never a nested watchdog.
$env:PC_GPU_MODE = ''
$env:PC_GPU_DISK_BYTES = ''; $env:TMO_SHARED_RENDER_OUT = ''; $env:TMO_SHARED_IMPORT = ''
$env:PC_GPU_SHARED_WHY = ''
$env:PC_GPU_WEIGHT = ''
if (-not $env:PC_GPU_QUEUE_TOKEN) { $env:PC_GPU_RAM_GB = ''; $env:PC_GPU_VRAM_GB = '' }
$env:PC_GPU_SOLO_MAX_S = ''
$env:TMO_IDLE_S = ''; $env:TMO_STEP = ''; $env:TMO_STEP_OUT = ''
$env:TMO_FATAL_PATTERN = ''
$env:TMO_GODOT_PROOF = ''; $env:TMO_EXPECT = ''
# Child commands may use tmo.bat too. Their own timeout must never overwrite this agent's resume note.
$env:TMO_REPO = ''; $env:TMO_OUT = ''; $env:TMO_LOG = ''; $env:TMO_ERR_LOG = ''
$env:TMO_COMPLETE_FILE = ''; $env:TMO_EXIT_GRACE_S = ''
if (-not $watch) {
  $spool = Join-Path (Get-ScratchParent) ("runner-step-" + [Guid]::NewGuid().ToString('N'))
  $outPath = Join-Path $spool 'stdout.log'
  $errPath = Join-Path $spool 'stderr.log'
  $job = $p = $files = $stdout = $stderr = $null
  $keepSpool = $true
  $mayBeRunning = $finished = $killAttempted = $false
  $displayHeld = $false
  try {
    try {
      $cwd = (Get-Location).Path
      $target = if (Test-Path -LiteralPath $Exe -PathType Leaf) { (Get-Item -LiteralPath $Exe).FullName }
                else { (Get-Command -Name $Exe -CommandType Application | Select-Object -First 1 -ErrorAction Stop).Source }
      $godotProof = $requireGodotProof -or (Test-GodotExecutable $target)
      $command = '"' + $target + '" ' + $argLine
      if ($target -match '\.(bat|cmd)$') { $command = '"' + $env:ComSpec + '" /d /s /c "' + $command + '"' }
      if ($stepOut) { $stepOut = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($stepOut) }
      Initialize-RunTree
      $files = [RunnerStepFiles]::new([string]$stepOut)
      $null = [IO.Directory]::CreateDirectory($spool)
      $profile = New-GodotProfile $target $argLine
      if ($profile) { Write-Output "run_timeout: Godot profile: $profile" }
      $job = Start-WithGodotProfile $profile { [RunnerStep]::new($command, $cwd, $outPath, $errPath) }
      $p = [Diagnostics.Process]::GetProcessById($job.Pid)
      $null = $p.Handle
      $stdout = [RunnerStepOutput]::new($outPath, $false, $godotProof, $extraFatal)
      $stderr = [RunnerStepOutput]::new($errPath, $true, $godotProof, $extraFatal)
      if ($gpuToken) {
        Update-GpuClaim track @($p)
        $retainGpuClaim = $true
      }
      $beforeOutputs = @{}
      foreach ($path in $expected) { $beforeOutputs[$path] = Get-StepOutputStamp $path }
      if ($gpuToken) {
        # Both calls run on this watchdog's PowerShell thread. If the watchdog itself
        # is killed, Windows drops the owning thread's request.
        try {
          Initialize-ExecutionState
          # ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED
          $displayHeld = [RunnerExecutionState]::SetThreadExecutionState(2147483651) -ne 0
          $displayNote = if ($displayHeld) { 'display kept awake' }
            else { 'display not kept awake: SetThreadExecutionState returned zero' }
        } catch { $displayNote = "display not kept awake: $($_.Exception.Message)" }
        $displayReported = $true
        Write-Output "run_timeout: $stepName`: $displayNote"
      }
      $timer = [Diagnostics.Stopwatch]::StartNew()
      $mayBeRunning = $true
      Set-StepRec started ($true)
      $job.Resume()
    } catch {
      Write-KillLog $log "START FAILED $stepName ($Exe): $($_.Exception.Message)"
      Set-StepRec exit (125); Set-StepRec reason ("START FAILED: $($_.Exception.Message)")
      exit 125
    }
    $lastProgress = 0.0
    $lastCpu = 0
    $lastFiles = 0
    $waitForTree = $gpuToken -or $waitTree -or $godotProof -or $expected.Count
    while ($true) {
      # Observe exit before draining. Once the required writers have exited, even their final stderr bytes are visible.
      $rootExited = $p.HasExited
      $usage = $job.ReadUsage()
      $readOut = $stdout.Drain($true)
      $readErr = $stderr.Drain($true)
      $fatal = if ($stdout.KnownFatal) { $stdout.KnownFatal } else { $stderr.KnownFatal }
      $elapsed = $timer.Elapsed.TotalSeconds
      $fileCount = $files.Changes
      if ($readOut -or $readErr -or $usage.CpuTime -gt $lastCpu -or $fileCount -ne $lastFiles) {
        $lastProgress = $elapsed
      }
      $lastCpu = $usage.CpuTime
      $lastFiles = $fileCount
      $pendingOutput = $stdout.Pending -or $stderr.Pending
      if ($fatal) { $reason = "FATAL $fatal"; break }
      if ($soloMax -and $claimTimer.Elapsed.TotalSeconds -ge $soloMax) { $reason = "SOLO CAP after $soloMax s"; break }
      # Godot console launchers and steps that promise output also wait for their writers, like GPU and daemon steps.
      if ($rootExited -and (-not $waitForTree -or -not $usage.Active) -and -not $pendingOutput) {
        $finished = $true
        $retainGpuClaim = $false # GPU steps reach this branch only with an empty job.
        $keepSpool = [bool]$usage.Active
        Set-StepRec treeEmpty (-not $keepSpool)
        if ($keepSpool) { Write-Output "run_timeout: background output continues in $spool" }
        $code = $p.ExitCode
        $reason = 'exited'
        if ($code -eq 0) {
          foreach ($path in $expected) {
            $after = Get-StepOutputStamp $path
            $fresh = $false
            foreach ($file in $after.Keys) {
              if ($after[$file] -ne $beforeOutputs[$path][$file]) { $fresh = $true; break }
            }
            if (-not $fresh) {
              $code = 3; $reason = "missing, empty or stale output: $path"
              Write-Output "run_timeout: $stepName`: $reason"
              break
            }
          }
        }
        Set-StepRec exit ($code); Set-StepRec reason ($reason)
        if ($slotImportProject -and $code -eq 0) {
          $null = Invoke-SlotImportPhase $(if ($checkpointImport) { 'checkpoint' } else { 'complete' })
        }
        if ($sharedImport -and $code -eq 0) {
          try {
            Save-SharedGodotSeed $sharedImport
            Write-Output "shared Godot import complete: $($sharedImport.Snapshot); reimported=$(Get-GodotReimportCount $outPath)"
          } catch { Write-Output "run_timeout: shared import was not published: $($_.Exception.Message)" }
        }
        if ($renderDisk -and $code -eq 0) {
          try { Save-SharedRenderDisk $renderDisk }
          catch { Write-Output "run_timeout: render disk receipt not updated: $($_.Exception.Message)" }
        }
        if ($jobStatus -and $code -eq 0 -and $godotProof -and $argLine -match '(?:^|\s)--import(?:\s|$)') {
          try { $reimported = " reimported=$(Get-GodotReimportCount $outPath)" }
          catch { $reimported = ' reimported=unknown' }
        }
        exit $code
      }
      if ($elapsed -ge $Seconds) { $reason = 'CEILING'; break }
      if ($elapsed - $lastProgress -ge $idleSeconds) {
        $quietFor = [Math]::Round($elapsed - $lastProgress, 3)
        $reason = "IDLE after $idleSeconds s without output, new files or CPU progress ($quietFor s since last progress)"
        break
      }
      if (-not $pendingOutput) {
        $waitMs = [Math]::Min(250, ($Seconds - $elapsed) * 1000)
        $waitMs = [Math]::Min($waitMs, ($idleSeconds - ($elapsed - $lastProgress)) * 1000)
        if ($soloMax) { $waitMs = [Math]::Min($waitMs, ($soloMax - $claimTimer.Elapsed.TotalSeconds) * 1000) }
        Start-Sleep -Milliseconds ([int][Math]::Max(1, $waitMs))
      }
    }
    $stoppedAfter = [Math]::Round($elapsed, 3)
    Write-KillLog $log "STOPPING $stepName ($Exe): $reason at $stoppedAfter s"
    $killAttempted = $true
    try {
      Stop-StepTree $job $log $stepName
      $retainGpuClaim = $false
      $finished = $true
      while ($stdout.Drain($false)) { }
      while ($stderr.Drain($false)) { }
    } catch {
      Write-KillLog $log $_.Exception.Message
    }
    Write-KillLog $log "TIMEOUT $stepName ($Exe): $reason at $stoppedAfter s (ceiling $Seconds s). Child logs: $spool"
    Set-StepRec exit (124); Set-StepRec reason ("TIMEOUT $reason at $stoppedAfter s")
    exit 124
  } finally {
    try {
      if ($mayBeRunning -and -not $finished -and -not $killAttempted) {
        try {
          Stop-StepTree $job $log $stepName
          $retainGpuClaim = $false
        } catch { Write-KillLog $log $_.Exception.Message }
      }
      if ($retainGpuClaim) { Protect-GpuStepClaim $job $log }
    } finally {
      if ($displayHeld) {
        try {
          # ES_CONTINUOUS alone clears this thread's display and system requirements.
          if ([RunnerExecutionState]::SetThreadExecutionState(2147483648) -eq 0) {
            Write-Warning 'run_timeout: SetThreadExecutionState did not clear the display request'
          }
        } catch { Write-Warning "run_timeout: display request could not be cleared: $($_.Exception.Message)" }
      }
      if ($stdout) { $stdout.Dispose() }
      if ($stderr) { $stderr.Dispose() }
      if ($p) { $p.Dispose() }
      if ($files) { $files.Dispose() }
      if ($job) { $job.Dispose() }
      if ($finished -and -not $keepSpool) { Remove-CreatedProfile }
      if (-not $keepSpool) {
        # These are the files and the empty scratch directory created above.
        try {
          [IO.File]::Delete($outPath)
          [IO.File]::Delete($errPath)
          [IO.Directory]::Delete($spool)
        } catch { Write-Output "run_timeout: child log cleanup failed in $spool : $($_.Exception.Message)" }
      }
    }
  }
}
# Outer agents keep their original separate logs and repo/commit progress checks.
Initialize-RunTree
$launchUtc = [DateTime]::UtcNow
$timer = [Diagnostics.Stopwatch]::StartNew()
$lastProgress = 0.0
$scanEvery = 60.0
if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_SCAN_S) { $scanEvery = [double]$env:PC_TEST_SCAN_S }
$nextScan = $scanEvery
try {
  $profile = New-GodotProfile $Exe $argLine
  if ($profile) { Write-Output "run_timeout: Godot profile: $profile" }
  $p = Start-WithGodotProfile $profile {
    if ($argLine -ne '') { Start-Process -FilePath $Exe -ArgumentList $argLine -NoNewWindow -PassThru }
    else { Start-Process -FilePath $Exe -NoNewWindow -PassThru }
  }
} catch {
  "$(Get-Date -Format s) START FAILED $Exe $argLine : $_" | Out-File $log -Append -Encoding utf8
  Write-Output "run_timeout: could not start $Exe : $_"
  exit 125
}
$null = $p.Handle   # keeps the exit code readable after the process ends
$tree = @{ }; $tree[$p.Id] = $p
$cpuTicks = @{}
$completed = $false
try {
$poll = 5000
if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_POLL_MS) { $poll = [int]$env:PC_TEST_POLL_MS }
# Require active CPU work (10% of one core over a poll) so idle helper timers cannot mask a stalled agent.
$cpuMinTicks = [long]([Math]::Max(1, $poll) * 1000)
if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_CPU_MIN_TICKS) { $cpuMinTicks = [long]$env:PC_TEST_CPU_MIN_TICKS }
$completedQuietSince = $null
$completedSnapshot = ''
while ($true) {
  Update-RunTree $tree
  $remaining = [Math]::Max(1, [Math]::Min($poll, ($Seconds - $timer.Elapsed.TotalSeconds) * 1000))
  if ($p.WaitForExit([int]$remaining)) { $p.WaitForExit(); $completed = $true; exit $p.ExitCode }
  if (Test-TreeCpuProgress $tree $cpuTicks $cpuMinTicks) { $lastProgress = $timer.Elapsed.TotalSeconds }
  # Scan the checkout once a minute to avoid walking a large repo on every poll.
  if ($timer.Elapsed.TotalSeconds -ge $nextScan) {
    $after = Get-RunProgress $watchRepo $logs
    if (Test-RunProgress $before $after) { $lastProgress = $timer.Elapsed.TotalSeconds }
    $before = $after
    $nextScan = $timer.Elapsed.TotalSeconds + $scanEvery
  }
  if ($completeFile -and (Test-AgentCompleted $completeFile $logs $launchUtc)) {
    $cfItem = Get-Item -LiteralPath $completeFile -ErrorAction SilentlyContinue
    $lgItem = Get-Item -LiteralPath $logs[0] -ErrorAction SilentlyContinue
    $snap = "$($cfItem.Length):$($cfItem.LastWriteTimeUtc.Ticks):$($lgItem.Length):$($lgItem.LastWriteTimeUtc.Ticks)"
    if ($snap -ne $completedSnapshot) {
      $completedSnapshot = $snap
      $completedQuietSince = $timer.Elapsed.TotalSeconds
    } elseif (($timer.Elapsed.TotalSeconds - $completedQuietSince) -ge $exitGrace) {
      $after = Get-RunProgress $watchRepo $logs
      if (Test-RunProgress $before $after) {
        $before = $after
        $lastProgress = $timer.Elapsed.TotalSeconds
        $completedQuietSince = $timer.Elapsed.TotalSeconds
      } else {
        $quietSec = [Math]::Round($timer.Elapsed.TotalSeconds - $completedQuietSince, 1)
        Stop-RunTree $p $tree $log
        Write-KillLog $log "COMPLETED_REAPED after $quietSec s quiet linger ($completeFile + tokens used): verified dead tree of PID $($p.Id)"
        $completed = $true
        exit 0
      }
    }
  } else {
    $completedQuietSince = $null
    $completedSnapshot = ''
  }
  $reason = Get-StopReason $timer.Elapsed.TotalSeconds ($timer.Elapsed.TotalSeconds - $lastProgress) $Seconds $stall
  if ($p.HasExited) { $p.WaitForExit(); $completed = $true; exit $p.ExitCode }
  if ($reason) { break }
}
$secs = [int]$timer.Elapsed.TotalSeconds
Stop-RunTree $p $tree $log
Save-RunResume $watchRepo $watchOut $logs $reason $base
$laneInventory = Join-Path $PSScriptRoot 'lane_processes.ps1'
if ($env:PC_RUNNER_TEST -ne '1' -and (Test-Path -LiteralPath $laneInventory -PathType Leaf)) {
  . $laneInventory -Root $root -Library
  Write-LaneProcessReport $root | Out-File $log -Append -Encoding utf8
}
"$(Get-Date -Format s) TIMEOUT $reason after $secs s (ceiling $Seconds s), verified dead tree of PID $($p.Id): $Exe $argLine" | Out-File $log -Append -Encoding utf8
Write-Output "run_timeout: TIMEOUT $reason after $secs s, killed $Exe (PID $($p.Id)) and its children"
exit 124
} finally {
  # Reap on an unexpected watchdog error too. A successful queue launcher may deliberately start background jobs.
  if (-not $completed) {
    Update-RunTree $tree
    if (@($tree.Values | Where-Object { -not $_.HasExited }).Count) { Stop-RunTree $p $tree $log }
  }
  if ($completed) {
    # Only when no process this launch started is still alive (a queue launcher may leave background jobs on purpose).
    try { Update-RunTree $tree; if (-not @($tree.Values | Where-Object { -not $_.HasExited }).Count) { Remove-CreatedProfile } }
    catch { Write-Output "run_timeout: Godot profile kept for the janitor: $($_.Exception.Message)" }
  }
  foreach ($child in $tree.Values) { $child.Dispose() }
}
} finally {
  if ($sharedImport) {
    # Issue 4219 Dec 20 cross-review: Open-PayloadReadLock can return $null for Lock when pool\.lock is absent
    # (e.g. corrupt pool); the outer finally used to call Dispose() on a null and throw ahead of GPU claim
    # release. Guard both the Lock and the Dispose so the GPU claim always releases.
    if ($sharedImport.Lock) { $sharedImport.Lock.Dispose() }
    Write-JobStepEvidence (Format-SharedImportEvidence $sharedImport 'after_import')
  }
  if (-not $watch -and -not $displayReported) {
    $displayWhy = if ($jobGpu -eq 'none') { 'not a GPU step' }
      elseif ($script:pcStepRec.reason) { $script:pcStepRec.reason }
      else { 'step did not reach launch' }
    Write-Output "run_timeout: $stepName`: display not kept awake: $displayWhy"
  }
  if ($gpuToken -and -not $retainGpuClaim) {
    & $gpuNode $gpuHelper release $gpuRoot $gpuToken
    if ($LASTEXITCODE -ne 0) { Write-Output "GPU: release failed. Claim $gpuToken will be checked at next admission"; $jobBooking = 'release-failed' }
    else { Write-Output "GPU: released $gpuMode claim $gpuToken"; $jobBooking = 'released' }
  }
  $jobExit = if ($null -eq $script:pcStepRec.exit) { 'unknown' } else { $script:pcStepRec.exit }
  if (-not $watch -and $jobExit -eq 0 -and -not $gpuToken -and $env:PC_GPU_QUEUE_TOKEN -and $env:PC_GPU_QUEUE_JOB) {
    $ea = $ErrorActionPreference
    try {
      $ErrorActionPreference = 'Continue'
      $progOut = (& $gpuNode $gpuHelper record-progress $gpuRoot $stepName 'cpu' 2>&1 | ForEach-Object { [string]$_ }) -join ' '
      if ($LASTEXITCODE -ne 0) { Write-Output "GPU: step progress not recorded (exit $LASTEXITCODE): $progOut" }
    } catch { Write-Output "GPU: step progress not recorded: $($_.Exception.Message)" }
    finally { $ErrorActionPreference = $ea }
  }
  if ($lastWarmAttempt -and $jobBooking -eq 'released') {
    try {
      $verdict = if ($jobExit -eq 0) { 'passed' } else { 'failed' }
      & (Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1') slotgpuend $lastWarmAttempt $verdict
      if ($LASTEXITCODE -ne 0) { throw "slotgpuend exit $LASTEXITCODE" }
    } catch { Write-Output "GPU: warm slot kept: $($_.Exception.Message)" }
  }
  Write-JobStepEvidence "step $stepName end gpu=$jobGpu booking=$jobBooking exit=$jobExit$reimported"
  if ($script:stepRecord -and -not $watch) {
    try { Write-StepRecord } catch { Write-Output "run_timeout: step record not written: $($_.Exception.Message)" }
  }
  if ($watchdogSpan) { Stop-RunnerTiming $watchdogSpan }
}
