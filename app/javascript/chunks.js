// Chunk UI enhancements
document.addEventListener('DOMContentLoaded', function() {
  initChunkEnhancements();
  observeChunkMutations();
});

// Turbo compatibility - re-init on page changes
document.addEventListener('turbo:load', function() {
  initChunkEnhancements();
});

function initChunkEnhancements() {
  initChunkToggles();
  initCopyButtons();
  initGlobalToggles();
  addLineNumbers();
}

function initChunkToggles() {
  document.querySelectorAll('[data-chunk-expandable]').forEach(function(pre) {
    const button = pre.parentElement.querySelector('[data-expand-toggle]');
    if (!button || button.dataset.expandBound === 'true') return;

    button.dataset.expandBound = 'true';

    button.addEventListener('click', function() {
      if (pre.classList.contains('max-h-80')) {
        pre.classList.remove('max-h-80');
        pre.classList.add('max-h-none');
        button.textContent = 'Collapse';
      } else {
        pre.classList.add('max-h-80');
        pre.classList.remove('max-h-none');
        button.textContent = 'Expand';
      }
    });
  });
}

function initCopyButtons() {
  document.querySelectorAll('[data-copy-content]').forEach(function(button) {
    if (button.dataset.copyBound === 'true') return;

    button.dataset.copyBound = 'true';

    button.addEventListener('click', function() {
      const pre = button.parentElement.querySelector('[data-chunk-content]');
      if (!pre) return;

      navigator.clipboard.writeText(pre.textContent).then(function() {
        const original = button.textContent;
        button.textContent = 'Copied!';
        setTimeout(function() {
          button.textContent = original;
        }, 1500);
      }).catch(function() {
        button.textContent = 'Failed';
        setTimeout(function() {
          button.textContent = 'Copy';
        }, 1500);
      });
    });
  });
}

function initGlobalToggles() {
  const wrapToggle = document.querySelector('[data-wrap-toggle]');
  const lineToggle = document.querySelector('[data-line-toggle]');

  if (wrapToggle) {
    if (wrapToggle.dataset.toggleBound === 'true') {
      // already wired up
    } else {
      wrapToggle.dataset.toggleBound = 'true';
      wrapToggle.addEventListener('click', function() {
        document.querySelectorAll('[data-chunk-content]').forEach(function(pre) {
          if (pre.classList.contains('whitespace-pre-wrap')) {
            pre.classList.remove('whitespace-pre-wrap');
            pre.classList.add('whitespace-pre');
            wrapToggle.textContent = 'Wrap Text';
          } else {
            pre.classList.add('whitespace-pre-wrap');
            pre.classList.remove('whitespace-pre');
            wrapToggle.textContent = 'Raw Text';
          }
        });
      });
    }
  }

  if (lineToggle) {
    if (lineToggle.dataset.toggleBound === 'true') {
      // already wired up
    } else {
      lineToggle.dataset.toggleBound = 'true';
      lineToggle.addEventListener('click', function() {
        const isShowing = document.querySelector('[data-chunk-content].show-line-numbers');
        document.querySelectorAll('[data-chunk-content]').forEach(function(pre) {
          if (isShowing) {
            pre.classList.remove('show-line-numbers');
            lineToggle.textContent = 'Show Lines';
          } else {
            pre.classList.add('show-line-numbers');
            lineToggle.textContent = 'Hide Lines';
          }
        });
      });
    }
  }
}

function addLineNumbers() {
  document.querySelectorAll('[data-chunk-content]:not(.line-numbers-added)').forEach(function(pre) {
    pre.classList.add('line-numbers-added');
    const lines = pre.textContent.split('\n');
    if (lines.length <= 1) return;

    // Create line number overlay
    const lineContainer = document.createElement('div');
    lineContainer.className = 'line-numbers-overlay';
    
    for (let i = 1; i <= lines.length; i++) {
      const lineNum = document.createElement('div');
      lineNum.className = 'line-number';
      lineNum.textContent = i.toString();
      lineContainer.appendChild(lineNum);
    }

    pre.parentElement.style.position = 'relative';
    pre.parentElement.appendChild(lineContainer);
  });
}

function observeChunkMutations() {
  if (window.__chunkObserverInitialized) return;
  window.__chunkObserverInitialized = true;

  const observer = new MutationObserver(function(mutations) {
    let shouldInit = false;

    mutations.forEach(function(mutation) {
      mutation.addedNodes.forEach(function(node) {
        if (node.nodeType !== Node.ELEMENT_NODE) return;

        if (node.matches && node.matches('[data-chunk-content], [data-copy-content], [data-expand-toggle]')) {
          shouldInit = true;
          return;
        }

        if (node.querySelector && node.querySelector('[data-chunk-content], [data-copy-content], [data-expand-toggle]')) {
          shouldInit = true;
        }
      });
    });

    if (shouldInit) {
      requestAnimationFrame(initChunkEnhancements);
    }
  });

  observer.observe(document.body, { childList: true, subtree: true });
}
