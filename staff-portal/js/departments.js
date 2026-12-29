// Admin > Departments: a Super Admin makes departments and chooses the leader and the staff of each. The leader checks the daily
// reports of the staff and sends the report of the department (department_page, save_department). Load after admin-suite.js.
(function () {
  'use strict';
  const K = window.vxKit; if (!K) return;
  const { esc, rpc, say, dialog, pill, opts, head } = K;

  window.vxDepartments = async el => {
    const d = await rpc('department_page'), person = id => d.staff.find(s => s.id === id), branch = id => d.branches.find(b => b.id === id)?.name || 'All branches', staffOf = x => d.staff.filter(s => s.department_id === x.id), again = () => K.openAdmin('departments');
    const free = d.staff.filter(s => !d.departments.some(x => x.id === s.department_id && x.status === 'Active'));
    el.innerHTML = head('Departments', 'Each department sends one daily report. Its leader checks the reports of the staff first. This changes no permissions for money, members or loans.', '<button type="button" class="as-btn" data-new>Create department</button>')
      + (d.departments.length ? `<div class="as-groups">${d.departments.map(x => { const n = staffOf(x).length, on = x.status === 'Active', lead = person(x.leader_id); return `<div class="as-group"><div class="as-row" style="justify-content:space-between"><h3>${esc(x.name)}</h3>${pill(on ? 'Active' : 'Switched off', on ? 'ok' : 'bad')}</div>
        <div class="as-sub">${esc(branch(x.branch_id))}. ${n} staff.</div><div style="font-size:13px">${lead ? `Leader: <b>${esc(lead.name)}</b>` : on ? pill('Choose a leader', 'wait') + ' <span class="as-sub">Without one, no report is made.</span>' : 'No leader'}</div>
        <div class="as-row"><button type="button" class="as-btn alt sm" data-edit="${x.id}">Edit</button></div></div>`; }).join('')}</div>` : '<div class="as-card as-empty">No departments yet.</div>')
      + (free.length ? `<div class="as-card" style="margin-top:14px"><b>${free.length} staff in no department</b><p class="as-sub" style="margin:4px 0 0">${esc(free.map(s => s.name).join(', '))}. They still have their own daily report and count in the report of their branch.</p></div>` : '');
    const form = x => {
      const mine = new Set(x ? staffOf(x).map(s => s.id) : []);
      const dlg = dialog(x ? 'Edit ' + x.name : 'New department', `<div class="as-form"><label>Name<input class="pay-input" name="name" required minlength="2" maxlength="60" value="${esc(x?.name)}"></label>
        <label>Staff of<select class="pay-input" name="branch">${opts(d.branches.map(b => [b.id, b.name]), x?.branch_id || '', 'All branches')}</select></label>
        <label class="full">Leader<select class="pay-input" name="leader"></select><small>Checks the daily reports of the staff and sends the report of the department.</small></label>
        <fieldset class="full dp-staff"><legend>Staff</legend><div data-staff></div><small class="as-sub">A person can be in one department. Choosing somebody here takes them out of the other one.</small></fieldset>
        ${x ? `<label class="as-check full"><input type="checkbox" name="on" ${x.status === 'Active' ? 'checked' : ''}> <span>Department is active<small>Off: no more reports. Old reports stay.</small></span></label>` : ''}</div>`, {
        save: x ? 'Save changes' : 'Create department', onSave: async (f, v) => {
          await rpc('save_department', { p: { id: x?.id || null, name: v.get('name'), branch_id: v.get('branch') || null, leader_id: v.get('leader') || null, status: !x || v.has('on') ? 'Active' : 'Inactive', staff: v.getAll('staff') } });
          say(x ? 'Department saved' : 'Department created'); again();
        }
      });
      const f = dlg.querySelector('form').elements, box = dlg.querySelector('[data-staff]');
      const fill = first => {
        const list = d.staff.filter(s => !f.branch.value || s.branch_id === f.branch.value), lead = first ? x?.leader_id : f.leader.value;
        if (!first) { mine.clear(); box.querySelectorAll('input:checked').forEach(i => mine.add(i.value)); }
        f.leader.innerHTML = opts(list.map(s => [s.id, `${s.name}, ${K.roleName(s.role)}`]), lead || '', 'No leader yet');
        box.innerHTML = list.map(s => { const other = d.departments.find(y => y.id === s.department_id && y.id !== x?.id); return `<label class="as-check"><input type="checkbox" name="staff" value="${s.id}" ${mine.has(s.id) ? 'checked' : ''}> <span>${esc(s.name)}<small>${esc([K.roleName(s.role), s.branch, other && 'now in ' + other.name].filter(Boolean).join(', '))}</small></span></label>`; }).join('') || '<p class="as-sub">No active staff here.</p>';
      };
      f.branch.onchange = () => fill(); fill(true);
    };
    el.onclick = e => { const b = e.target.closest('[data-new],[data-edit]'); if (b) form(d.departments.find(x => x.id === b.dataset.edit)); };
  };
})();
