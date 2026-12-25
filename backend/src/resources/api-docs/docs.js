'use strict';
(function () {
  const GROUPS = [
    ['company', 'Company HR'],
    ['administration', 'Administration'],
    ['self-service', 'Self-service'],
    ['auth', 'Authentication'],
    ['platform', 'Platform']
  ];
  const METHODS = ['get', 'post', 'put', 'delete'];
  const search = document.getElementById('search');
  let method = '';
  let expanded = false;

  document.getElementById('host').textContent = window.location.host;

  // Swagger's own filter only matches tag names. This one also matches path, summary and method.
  const SearchPlugin = () => ({
    fn: {
      opsFilter: (taggedOps, phrase) => {
        const [verb, text] = String(phrase).split('|');
        const words = (text || '').toLowerCase().split(/\s+/).filter(Boolean);
        return taggedOps
          .map((group, tag) => group.update('operations', (operations) => operations.filter((op) => {
            if (verb && op.get('method') !== verb) return false;
            const haystack = [tag, op.get('path'), op.get('method'), op.getIn(['operation', 'summary'])]
              .join(' ').toLowerCase();
            return words.every((word) => haystack.includes(word));
          })))
          .filter((group) => group.get('operations').size > 0);
      }
    }
  });

  // Both tokens use the Authorization header, so choose the right one for each call.
  function chooseToken(request) {
    const path = new URL(request.url, window.location.origin).pathname;
    if (!path.startsWith('/api/')) return request;
    const authorized = window.ui.authSelectors.authorized().toJS();
    const value = (name) => authorized[name] && authorized[name].value;
    const platform = value('platformToken');
    const company = value('companyToken');
    const workspace = request.headers['X-HRMS-Workspace'];
    const publicCall = /\/login$|\/accept-admin-invite$/.test(path);
    delete request.headers.Authorization;
    if (publicCall) return request;
    if (path.startsWith('/api/platform/')) {
      delete request.headers['X-HRMS-Workspace'];
      if (platform) request.headers.Authorization = 'Bearer ' + platform;
    } else if (workspace && platform) {
      request.headers.Authorization = 'Bearer ' + platform;
    } else {
      delete request.headers['X-HRMS-Workspace'];
      if (company) request.headers.Authorization = 'Bearer ' + company;
    }
    return request;
  }

  function applyFilter() {
    const text = search.value.trim();
    window.ui.layoutActions.updateFilter(method || text ? method + '|' + text : '');
  }

  function select(id) {
    document.querySelectorAll('#groups button').forEach((button) => {
      button.setAttribute('aria-selected', String(button.dataset.group === id));
    });
    const url = '/v3/api-docs/' + id;
    window.ui.specActions.updateUrl(url);
    window.ui.specActions.download(url);
    window.history.replaceState(null, '', '?group=' + id);
  }

  const wanted = new URLSearchParams(window.location.search).get('group');
  const first = GROUPS.some(([id]) => id === wanted) ? wanted : GROUPS[0][0];

  window.ui = SwaggerUIBundle({
    url: '/v3/api-docs/' + first,
    dom_id: '#swagger-ui',
    plugins: [SearchPlugin],
    deepLinking: true,
    filter: true,
    persistAuthorization: true,
    displayRequestDuration: true,
    displayOperationId: false,
    docExpansion: 'list',
    defaultModelsExpandDepth: 0,
    defaultModelExpandDepth: 3,
    tagsSorter: 'alpha',
    showExtensions: false,
    syntaxHighlight: { theme: 'nord' },
    validatorUrl: null,
    requestInterceptor: chooseToken
  });

  const groups = document.getElementById('groups');
  GROUPS.forEach(([id, label]) => {
    const button = document.createElement('button');
    button.type = 'button';
    button.role = 'tab';
    button.dataset.group = id;
    button.textContent = label;
    button.setAttribute('aria-selected', String(id === first));
    button.addEventListener('click', () => select(id));
    groups.appendChild(button);
  });

  const chips = document.getElementById('methods');
  METHODS.forEach((verb) => {
    const chip = document.createElement('button');
    chip.type = 'button';
    chip.className = 'method ' + verb;
    chip.textContent = verb.toUpperCase();
    chip.setAttribute('aria-pressed', 'false');
    chip.addEventListener('click', () => {
      method = method === verb ? '' : verb;
      chips.querySelectorAll('button').forEach((other) => {
        other.setAttribute('aria-pressed', String(other === chip && method === verb));
      });
      applyFilter();
    });
    chips.appendChild(chip);
  });

  search.addEventListener('input', applyFilter);

  document.getElementById('expand').addEventListener('click', (event) => {
    expanded = !expanded;
    event.target.textContent = expanded ? 'Collapse all' : 'Expand all';
    document.querySelectorAll('.opblock-tag').forEach((tag) => {
      if ((tag.getAttribute('data-is-open') === 'true') !== expanded) tag.click();
    });
  });
})();
