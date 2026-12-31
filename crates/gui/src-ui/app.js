// WuBoot — Wizard controller
const { invoke } = window.__TAURI__.core;

let currentStep = 1;
const totalSteps = 5;

// App state
const state = {
  isoPath: '',
  isoInfo: null,
  selectedEdition: '',
  vhdPath: '',
  vhdSizeGb: 64,
  systemInfo: null,
  diskSpace: null,
};

// ── Initialization ──────────────────────────────────────────────

document.addEventListener('DOMContentLoaded', async () => {
  // Load version
  try {
    const version = await invoke('get_version');
    document.getElementById('version-label').textContent = `v${version}`;
  } catch (_) {}

  // Load system info
  try {
    state.systemInfo = await invoke('get_system_info');
  } catch (_) {}

  // Detect preferred color scheme
  if (window.matchMedia('(prefers-color-scheme: dark)').matches) {
    document.documentElement.setAttribute('data-theme', 'dark');
  }

  // Set default VHD path
  const userProfile = 'C:\\WuBoot';
  state.vhdPath = `${userProfile}\\windows.vhdx`;
  document.getElementById('vhd-path').value = state.vhdPath;

  updateNavButtons();
});

// ── Theme toggle ────────────────────────────────────────────────

function toggleTheme() {
  const html = document.documentElement;
  const current = html.getAttribute('data-theme');
  html.setAttribute('data-theme', current === 'dark' ? 'light' : 'dark');
}

// ── Navigation ──────────────────────────────────────────────────

function goNext() {
  if (currentStep === 4) {
    startInstall();
    return;
  }
  if (currentStep < totalSteps) {
    setStep(currentStep + 1);
  }
}

function goBack() {
  if (currentStep > 1) {
    setStep(currentStep - 1);
  }
}

function setStep(step) {
  // Mark previous steps as completed
  for (let i = 1; i < step; i++) {
    const el = document.querySelector(`.step[data-step="${i}"]`);
    el.classList.remove('active');
    el.classList.add('completed');
  }

  // Mark current step as active
  for (let i = step; i <= totalSteps; i++) {
    const el = document.querySelector(`.step[data-step="${i}"]`);
    el.classList.remove('completed', 'active');
    if (i === step) el.classList.add('active');
  }

  // Show the right page
  document.querySelectorAll('.page').forEach(p => p.classList.remove('active'));
  document.getElementById(`page-${step}`).classList.add('active');

  currentStep = step;

  // Page-specific setup
  if (step === 2) populateEditions();
  if (step === 3) loadDiskSpace();
  if (step === 4) populateReview();

  updateNavButtons();
}

function updateNavButtons() {
  const backBtn = document.getElementById('btn-back');
  const nextBtn = document.getElementById('btn-next');

  backBtn.disabled = currentStep <= 1 || currentStep >= 5;

  if (currentStep === 5) {
    nextBtn.style.display = 'none';
    backBtn.style.display = 'none';
    return;
  }

  nextBtn.style.display = '';
  backBtn.style.display = '';

  if (currentStep === 4) {
    nextBtn.innerHTML = `
      <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" width="16" height="16">
        <path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/>
      </svg>
      Install
    `;
    nextBtn.classList.add('btn-install');
    nextBtn.disabled = false;
  } else {
    nextBtn.innerHTML = `
      Next
      <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" width="16" height="16">
        <path d="M5 12h14"/><path d="M12 5l7 7-7 7"/>
      </svg>
    `;
    nextBtn.classList.remove('btn-install');
  }

  // Enable/disable next based on requirements
  switch (currentStep) {
    case 1:
      nextBtn.disabled = !state.isoPath;
      break;
    case 2:
      nextBtn.disabled = !state.selectedEdition;
      break;
    case 3:
      nextBtn.disabled = !state.vhdPath;
      break;
    default:
      nextBtn.disabled = false;
  }
}

// ── Step 1: ISO selection ───────────────────────────────────────

async function browseIso() {
  try {
    const path = await invoke('browse_iso');
    if (path) {
      state.isoPath = path;
      document.getElementById('iso-path').value = path;

      // Read ISO info
      try {
        state.isoInfo = await invoke('read_iso_info', { path });
        checkWarnings();
      } catch (e) {
        showWarning('warnings-1', 'error', `Could not read ISO: ${e}`);
      }

      updateNavButtons();
    }
  } catch (e) {
    showWarning('warnings-1', 'error', `Browse failed: ${e}`);
  }
}

function checkWarnings() {
  const container = document.getElementById('warnings-1');
  container.innerHTML = '';
  container.style.display = 'none';

  if (state.systemInfo) {
    if (state.systemInfo.bitlocker_active) {
      showWarning('warnings-1', 'warn',
        'BitLocker is active on this system. Boot configuration changes may require the recovery key.');
    }
    if (state.systemInfo.secure_boot && state.isoInfo) {
      const build = parseInt(state.isoInfo.build_number);
      if (build < 10240) {
        showWarning('warnings-1', 'warn',
          'Secure Boot is enabled but this ISO predates Windows 10. The VHD boot may require Secure Boot to be disabled.');
      }
    }
  }
}

// ── Step 2: Edition selection ───────────────────────────────────

function populateEditions() {
  const list = document.getElementById('edition-list');
  list.innerHTML = '';

  if (!state.isoInfo) return;

  // ISO summary
  document.getElementById('iso-name').textContent = state.isoPath.split('\\').pop();
  document.getElementById('iso-arch').textContent = state.isoInfo.architecture;
  document.getElementById('iso-build').textContent = state.isoInfo.build_number;
  document.getElementById('iso-size').textContent = formatBytes(state.isoInfo.size_bytes);

  state.isoInfo.editions.forEach(edition => {
    const div = document.createElement('div');
    div.className = 'edition-option' + (state.selectedEdition === edition ? ' selected' : '');
    div.tabIndex = 0;
    div.innerHTML = `
      <div class="edition-radio"></div>
      <span class="edition-name">${edition}</span>
    `;
    div.addEventListener('click', () => selectEdition(edition));
    div.addEventListener('keydown', e => {
      if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); selectEdition(edition); }
    });
    list.appendChild(div);
  });
}

function selectEdition(edition) {
  state.selectedEdition = edition;
  document.querySelectorAll('.edition-option').forEach(el => {
    el.classList.toggle('selected', el.querySelector('.edition-name').textContent === edition);
  });
  updateNavButtons();
}

// ── Step 3: Storage ─────────────────────────────────────────────

async function browseVhd() {
  try {
    const path = await invoke('browse_vhd_location');
    if (path) {
      state.vhdPath = path;
      document.getElementById('vhd-path').value = path;
      await loadDiskSpace();
      updateNavButtons();
    }
  } catch (e) {
    showWarning('warnings-3', 'error', `Browse failed: ${e}`);
  }
}

function updateSizeLabel() {
  const val = document.getElementById('vhd-size').value;
  state.vhdSizeGb = parseInt(val);
  document.getElementById('vhd-size-label').textContent = `${val} GB`;
  updateSpaceBar();
}

async function loadDiskSpace() {
  const path = state.vhdPath || 'C:\\';
  try {
    state.diskSpace = await invoke('get_disk_space', { path });
    updateSpaceBar();
  } catch (_) {}
}

function updateSpaceBar() {
  if (!state.diskSpace) return;

  const total = state.diskSpace.total_bytes;
  const free = state.diskSpace.free_bytes;
  const used = total - free;
  const vhd = state.vhdSizeGb * 1073741824;

  const usedPct = (used / total) * 100;
  const vhdPct = (vhd / total) * 100;

  document.getElementById('space-bar-used').style.width = `${usedPct}%`;
  document.getElementById('space-bar-vhd').style.width = `${Math.min(vhdPct, 100 - usedPct)}%`;
  document.getElementById('space-free').textContent = `${formatBytes(free)} free`;
  document.getElementById('space-total').textContent = `of ${formatBytes(total)}`;

  const warnings = document.getElementById('warnings-3');
  warnings.innerHTML = '';
  warnings.style.display = 'none';

  if (vhd > free) {
    showWarning('warnings-3', 'error', `Not enough disk space. The VHD needs ${formatBytes(vhd)} but only ${formatBytes(free)} is available.`);
  } else if (vhd > free * 0.8) {
    showWarning('warnings-3', 'warn', `This VHD will use most of the available disk space. Consider a smaller size or a different drive.`);
  }
}

// ── Step 4: Review ──────────────────────────────────────────────

function populateReview() {
  document.getElementById('review-iso').textContent = state.isoPath.split('\\').pop() || '—';
  document.getElementById('review-edition').textContent = state.selectedEdition || '—';
  document.getElementById('review-arch').textContent = state.isoInfo?.architecture || '—';
  document.getElementById('review-vhd').textContent = state.vhdPath || '—';
  document.getElementById('review-size').textContent = `${state.vhdSizeGb} GB`;
  document.getElementById('review-firmware').textContent = state.systemInfo?.firmware || '—';

  const warnings = document.getElementById('warnings-4');
  warnings.innerHTML = '';
  warnings.style.display = 'none';

  if (state.systemInfo?.bitlocker_active) {
    showWarning('warnings-4', 'warn', 'BitLocker is active. You may need your recovery key after boot configuration changes.');
  }
}

// ── Step 5: Install ─────────────────────────────────────────────

async function startInstall() {
  setStep(5);

  const stages = [
    { pct: 5, msg: 'Creating virtual hard disk…' },
    { pct: 15, msg: 'Formatting VHD…' },
    { pct: 25, msg: 'Mounting Windows ISO…' },
    { pct: 40, msg: 'Applying Windows image…' },
    { pct: 70, msg: 'Applying Windows image… (this may take a while)' },
    { pct: 85, msg: 'Configuring boot entry…' },
    { pct: 95, msg: 'Finalizing…' },
  ];

  try {
    const result = await invoke('start_install', {
      isoPath: state.isoPath,
      edition: state.selectedEdition,
      vhdPath: state.vhdPath,
      vhdSizeGb: state.vhdSizeGb,
    });

    // Simulate progress (real implementation will use events)
    for (const stage of stages) {
      await sleep(600);
      setProgress(stage.pct, stage.msg);
    }

    await sleep(400);
    setProgress(100, 'Done!');
    await sleep(300);

    // Show completion
    document.getElementById('install-progress').style.display = 'none';
    document.getElementById('install-done').style.display = '';

  } catch (e) {
    setProgress(0, '');
    document.getElementById('progress-title').textContent = 'Installation Failed';
    document.getElementById('progress-message').textContent = String(e);
    document.querySelector('.progress-spinner').style.display = 'none';
    document.querySelector('.progress-bar-container').style.display = 'none';
    document.getElementById('progress-percent').style.display = 'none';
  }
}

function setProgress(pct, message) {
  document.getElementById('progress-bar').style.width = `${pct}%`;
  document.getElementById('progress-percent').textContent = `${pct}%`;
  if (message) {
    document.getElementById('progress-message').textContent = message;
  }
}

// ── Utilities ───────────────────────────────────────────────────

function showWarning(containerId, level, message) {
  const container = document.getElementById(containerId);
  container.style.display = '';
  const icon = level === 'error'
    ? '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" width="18" height="18"><circle cx="12" cy="12" r="10"/><path d="M15 9l-6 6"/><path d="M9 9l6 6"/></svg>'
    : '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" width="18" height="18"><path d="M10.29 3.86L1.82 18a2 2 0 001.71 3h16.94a2 2 0 001.71-3L13.71 3.86a2 2 0 00-3.42 0z"/><path d="M12 9v4"/><circle cx="12" cy="17" r="0.5" fill="currentColor"/></svg>';
  container.innerHTML += `<div class="warning-item ${level}">${icon}<span>${message}</span></div>`;
}

function formatBytes(bytes) {
  if (bytes === 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  const i = Math.floor(Math.log(bytes) / Math.log(1024));
  const val = (bytes / Math.pow(1024, i)).toFixed(i > 1 ? 1 : 0);
  return `${val} ${units[i]}`;
}

function sleep(ms) {
  return new Promise(resolve => setTimeout(resolve, ms));
}
