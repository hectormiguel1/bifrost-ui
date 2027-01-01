// Shared behavior for the Bifröst UI docs site. No dependencies. Load with <script defer>.
(function () {
  'use strict';

  var THEME_KEY = 'bifrost-ui-theme';
  var root = document.documentElement;

  function el(tag, className, text) {
    var node = document.createElement(tag);
    if (className) node.className = className;
    if (text != null) node.textContent = text;
    return node;
  }

  function plural(n, word) {
    return n + ' ' + (n === 1 ? word : word + 's');
  }

  /* Theme */

  function readStoredTheme() {
    try {
      return localStorage.getItem(THEME_KEY);
    } catch (_) {
      return null;
    }
  }

  function systemTheme() {
    return window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
  }

  function applyTheme(theme) {
    root.dataset.theme = theme;
    var toggle = document.getElementById('theme-toggle');
    if (toggle) toggle.textContent = theme === 'light' ? 'Dark' : 'Light';
    document.querySelectorAll('img[data-dark][data-light]').forEach(function (img) {
      var src = theme === 'light' ? img.dataset.light : img.dataset.dark;
      if (img.getAttribute('src') !== src) img.src = src;
    });
  }

  function initTheme() {
    applyTheme(readStoredTheme() || systemTheme());
    var toggle = document.getElementById('theme-toggle');
    if (!toggle) return;
    toggle.addEventListener('click', function () {
      var next = root.dataset.theme === 'light' ? 'dark' : 'light';
      try {
        localStorage.setItem(THEME_KEY, next);
      } catch (_) {
        // Storage is blocked. The theme still changes for this page view.
      }
      applyTheme(next);
    });
  }

  /* Mobile drawer */

  function initDrawer() {
    var sidebar = document.getElementById('sidebar');
    var toggle = document.getElementById('nav-toggle');
    if (!sidebar || !toggle) return;

    function setOpen(open) {
      sidebar.classList.toggle('is-open', open);
      toggle.setAttribute('aria-expanded', String(open));
    }

    toggle.addEventListener('click', function () {
      setOpen(!sidebar.classList.contains('is-open'));
    });
    sidebar.addEventListener('click', function (event) {
      if (event.target.closest('a')) setOpen(false);
    });
    document.addEventListener('keydown', function (event) {
      if (event.key === 'Escape') setOpen(false);
    });
  }

  /* Right-hand table of contents with scroll-spy */

  function initToc() {
    var list = document.getElementById('toc-list');
    var main = document.getElementById('main');
    if (!list || !main || list.children.length) return;

    var headings = Array.prototype.slice.call(main.querySelectorAll('h2[id], h3[id]'));
    var links = {};
    headings.forEach(function (heading) {
      var link = el('a', heading.tagName === 'H3' ? 'toc-sub' : '', heading.textContent);
      link.href = '#' + heading.id;
      links[heading.id] = link;
      var item = el('li');
      item.appendChild(link);
      list.appendChild(item);
    });

    if (!('IntersectionObserver' in window)) return;
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        Object.keys(links).forEach(function (id) {
          links[id].classList.toggle('is-active', id === entry.target.id);
        });
      });
    }, { rootMargin: '-72px 0px -70% 0px' });
    headings.forEach(function (heading) {
      observer.observe(heading);
    });
  }

  /* Copy buttons on code blocks */

  function initCopyButtons() {
    document.querySelectorAll('.prose pre').forEach(function (pre) {
      var button = el('button', 'copy-btn', 'Copy');
      button.type = 'button';
      pre.appendChild(button);
      button.addEventListener('click', function () {
        // Read the text without the button's own label.
        var text = Array.prototype.filter.call(pre.childNodes, function (node) {
          return node !== button;
        }).map(function (node) {
          return node.textContent;
        }).join('');
        var label = 'Copied';
        Promise.resolve()
          .then(function () {
            return navigator.clipboard.writeText(text);
          })
          .catch(function () {
            label = 'Failed';
          })
          .then(function () {
            button.textContent = label;
            setTimeout(function () {
              button.textContent = 'Copy';
            }, 1600);
          });
      });
    });
  }

  /* API explorer: runs only on pages with #api-root and window.BIFROST_UI_API */

  var KIND_BADGE = {
    proc: 'badge-blue',
    struct: 'badge-mint',
    enum: 'badge-violet',
    bit_set: 'badge-violet',
    union: 'badge-violet',
    const: 'badge-amber',
    type: 'badge-red'
  };

  function fieldText(field) {
    if (typeof field === 'string') return field;
    var text = [field.name, field.type].filter(Boolean).join(': ');
    return text || JSON.stringify(field);
  }

  function symbolHaystack(sym) {
    return [sym.name, sym.sig, sym.doc, sym.root_alias].filter(Boolean).join(' ').toLowerCase();
  }

  function initApi(rootNode, data) {
    var search = document.getElementById('api-search');
    var pkgFilters = document.getElementById('api-pkg-filters');
    var kindFilters = document.getElementById('api-kind-filters');
    var portFilters = document.getElementById('api-portability');
    var count = document.getElementById('api-count');
    var repoUrl = (data.repo_url || '').replace(/\/$/, '');
    var totalSymbols = data.packages.reduce(function (n, pkg) {
      return n + pkg.symbols.length;
    }, 0);

    var defaults = { query: '', pkg: 'all', kind: 'all', portability: 'all' };
    var state = Object.assign({}, defaults);

    // Lookup tables for deep links: element ids and ui.<root_alias> names.
    var aliases = {};
    data.packages.forEach(function (pkg) {
      pkg.symbols.forEach(function (sym) {
        if (sym.root_alias) aliases[sym.root_alias] = pkg.name + '.' + sym.name;
      });
    });

    function symbolVisible(pkg, sym) {
      if (state.pkg !== 'all' && pkg.name !== state.pkg) return false;
      if (state.portability === 'portable' && !pkg.portable) return false;
      if (state.portability === 'native' && pkg.portable) return false;
      if (state.kind === 'root-alias' && !sym.root_alias) return false;
      if (state.kind === 'type') {
        if (sym.kind !== 'type' && sym.kind !== 'bit_set' && sym.kind !== 'union') return false;
      } else if (state.kind !== 'all' && state.kind !== 'root-alias' && sym.kind !== state.kind) {
        return false;
      }
      return !state.query || symbolHaystack(sym).indexOf(state.query) !== -1;
    }

    function packageHeader(pkg) {
      var head = el('div', 'api-pkg-head');
      var title = el('h2', '', pkg.name);
      title.id = 'pkg-' + pkg.name;
      head.appendChild(title);
      head.appendChild(el('code', '', pkg.import_path));
      head.appendChild(el('span', 'badge ' + (pkg.portable ? 'badge-mint' : 'badge-amber'),
        pkg.portable ? 'Portable' : 'Native Vulkan'));
      head.appendChild(el('span', 'badge ' + (pkg.root_reexported ? 'badge-blue' : 'badge-violet'),
        pkg.root_reexported ? 'ui.* facade' : 'Direct import'));

      if (pkg.summary) head.appendChild(el('p', 'api-pkg-summary', pkg.summary));
      var fileCount = Array.isArray(pkg.files) ? pkg.files.length : pkg.files;
      var meta = [plural(fileCount, 'file')];
      if (pkg.internal_deps && pkg.internal_deps.length) {
        meta.push('internal deps: ' + pkg.internal_deps.join(', '));
      }
      head.appendChild(el('p', 'api-pkg-meta', meta.join(' · ')));
      return head;
    }

    function symbolCard(pkg, sym) {
      var id = pkg.name + '.' + sym.name;
      var card = el('article', 'api-item');
      card.id = id;

      var head = el('div', 'api-item-head');
      var name = el('a', 'api-name', sym.name);
      name.href = '#' + id;
      head.appendChild(name);
      head.appendChild(el('span', 'badge ' + (KIND_BADGE[sym.kind] || ''), sym.kind));
      if (sym.root_alias) head.appendChild(el('span', 'badge badge-blue', 'ui.' + sym.root_alias));
      var buildText = Array.isArray(sym.build) ? sym.build.join(' ') : (sym.build || '');
      if (buildText) {
        head.appendChild(el('span', 'badge badge-amber', buildText.indexOf('#+build') === 0 ? buildText : '#+build ' + buildText));
      }
      card.appendChild(head);

      card.appendChild(el('code', 'api-sig', sym.sig));
      if (sym.doc) card.appendChild(el('p', 'api-doc', sym.doc));

      var fields = sym.fields || [];
      if (fields.length > 0) {
        var details = el('details', 'api-fields');
        details.appendChild(el('summary', '', 'Fields (' + fields.length + ')'));
        var list = el('ul');
        fields.forEach(function (field) {
          list.appendChild(el('li', '', fieldText(field)));
        });
        details.appendChild(list);
        card.appendChild(details);
      }

      if (repoUrl && sym.file) {
        var source = el('a', 'api-source', sym.file + ':' + sym.line);
        source.href = repoUrl + '/' + sym.file + '#L' + sym.line;
        source.target = '_blank';
        source.rel = 'noopener';
        card.appendChild(source);
      }
      return card;
    }

    function render() {
      var fragment = document.createDocumentFragment();
      var shown = 0;
      var packagesShown = 0;
      data.packages.forEach(function (pkg) {
        var symbols = pkg.symbols.filter(function (sym) {
          return symbolVisible(pkg, sym);
        });
        if (!symbols.length) return;
        packagesShown += 1;
        shown += symbols.length;
        var section = el('section', 'api-pkg');
        section.appendChild(packageHeader(pkg));
        symbols.forEach(function (sym) {
          section.appendChild(symbolCard(pkg, sym));
        });
        fragment.appendChild(section);
      });
      if (!shown) {
        fragment.appendChild(el('p', 'api-empty', 'No symbols match these filters.'));
      }
      rootNode.replaceChildren(fragment);
      count.textContent = 'Showing ' + shown + ' of ' + totalSymbols + ' symbols across ' +
        plural(packagesShown, 'package');
      syncPills();
    }

    function setPressed(buttons, isActive) {
      buttons.forEach(function (button) {
        var active = isActive(button);
        button.classList.toggle('is-active', active);
        button.setAttribute('aria-pressed', String(active));
      });
    }

    function syncPills() {
      setPressed(Array.prototype.slice.call(pkgFilters.querySelectorAll('[data-pkg]')), function (b) {
        return b.dataset.pkg === state.pkg;
      });
      setPressed(Array.prototype.slice.call(kindFilters.querySelectorAll('[data-kind]')), function (b) {
        return b.dataset.kind === state.kind;
      });
      setPressed(Array.prototype.slice.call(portFilters.querySelectorAll('[data-portability]')), function (b) {
        return b.dataset.portability === state.portability;
      });
    }

    function buildPackagePills() {
      var all = el('button', 'filter-pill', 'All ' + totalSymbols);
      all.type = 'button';
      all.dataset.pkg = 'all';
      pkgFilters.appendChild(all);
      data.packages.forEach(function (pkg) {
        var pill = el('button', 'filter-pill', pkg.name + ' ' + pkg.symbols.length);
        pill.type = 'button';
        pill.dataset.pkg = pkg.name;
        pkgFilters.appendChild(pill);
      });
    }

    function resetFilters() {
      state = Object.assign({}, defaults);
      search.value = '';
    }

    function revealHash() {
      var id = decodeURIComponent(location.hash.slice(1));
      if (id.indexOf('ui.') === 0) id = aliases[id.slice(3)] || '';
      if (!id) return;
      var node = document.getElementById(id);
      var filtered = state.query || state.pkg !== 'all' || state.kind !== 'all' || state.portability !== 'all';
      if (!node && filtered) {
        resetFilters();
        render();
        node = document.getElementById(id);
      }
      if (node) node.scrollIntoView({ block: 'start' });
    }

    buildPackagePills();

    pkgFilters.addEventListener('click', function (event) {
      var button = event.target.closest('[data-pkg]');
      if (!button) return;
      state.pkg = button.dataset.pkg;
      render();
    });
    kindFilters.addEventListener('click', function (event) {
      var button = event.target.closest('[data-kind]');
      if (!button) return;
      state.kind = button.dataset.kind;
      render();
    });
    portFilters.addEventListener('click', function (event) {
      var button = event.target.closest('[data-portability]');
      if (!button) return;
      state.portability = button.dataset.portability;
      render();
    });

    search.addEventListener('input', function () {
      state.query = search.value.trim().toLowerCase();
      render();
    });
    search.addEventListener('keydown', function (event) {
      if (event.key !== 'Escape') return;
      search.value = '';
      state.query = '';
      render();
    });

    document.addEventListener('keydown', function (event) {
      if (event.key !== '/' || event.ctrlKey || event.metaKey || event.altKey) return;
      var target = event.target;
      var typing = target.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(target.tagName);
      if (typing) return;
      event.preventDefault();
      search.focus();
      search.select();
    });

    window.addEventListener('hashchange', revealHash);
    render();
    revealHash();
  }

  /* Boot */

  initTheme();
  initDrawer();
  initToc();
  initCopyButtons();

  var apiRoot = document.getElementById('api-root');
  if (apiRoot && window.BIFROST_UI_API) {
    initApi(apiRoot, window.BIFROST_UI_API);
  }
})();
