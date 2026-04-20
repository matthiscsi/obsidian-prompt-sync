// ==UserScript==
// @name         ChatGPT Obsidian Export
// @namespace    https://github.com/openai/codex
// @version      0.1.0
// @description  Experimental browser export of the visible ChatGPT conversation to an Obsidian-ready Markdown file.
// @match        https://chatgpt.com/*
// @match        https://chat.openai.com/*
// @grant        GM_download
// ==/UserScript==

(function () {
  'use strict';

  const BUTTON_ID = 'chatgpt-obsidian-export-button';

  function slugify(value) {
    return String(value || 'chatgpt-session')
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, '-')
      .replace(/^-+|-+$/g, '') || 'chatgpt-session';
  }

  function escapeYaml(value) {
    return `'${String(value ?? '').replace(/'/g, "''")}'`;
  }

  function getTitle() {
    const heading = document.querySelector('h1');
    if (heading && heading.textContent.trim()) {
      return heading.textContent.trim();
    }

    const title = document.title.replace(/\s*[-|].*$/, '').trim();
    return title || 'ChatGPT session';
  }

  function getMessageBlocks() {
    const selectors = [
      '[data-message-author-role]',
      'article[data-testid^="conversation-turn-"]'
    ];

    const nodes = document.querySelectorAll(selectors.join(','));
    const blocks = [];

    nodes.forEach((node) => {
      const role = node.getAttribute('data-message-author-role')
        || (node.textContent.includes('You said:') ? 'user' : 'assistant');
      const text = node.innerText ? node.innerText.trim() : '';
      if (!text) {
        return;
      }

      blocks.push({ role, text });
    });

    return blocks;
  }

  function buildMarkdown() {
    const title = getTitle();
    const created = new Date().toISOString();
    const blocks = getMessageBlocks();
    const transcript = blocks.length
      ? blocks.map((block) => `### ${block.role === 'user' ? 'User' : 'Assistant'}\n\n${block.text}`).join('\n\n')
      : 'No visible transcript text could be extracted from the current page.';

    return [
      '---',
      `source: ${escapeYaml('chatgpt')}`,
      `created: ${escapeYaml(created)}`,
      `project: ${escapeYaml('chatgpt')}`,
      `repo: ${escapeYaml('')}`,
      'tags:',
      `  - ${escapeYaml('ai')}`,
      `  - ${escapeYaml('chatgpt')}`,
      `  - ${escapeYaml('browser-export')}`,
      '---',
      '',
      `# ${title}`,
      '',
      '## Samenvatting',
      '- Vul hier kort de essentie van dit gesprek in.',
      '',
      '## Belangrijke beslissingen',
      '- Noteer hier de beslissingen of conclusies.',
      '',
      '## Volgende stappen',
      '- Noteer hier de eerstvolgende actie.',
      '',
      '## Transcript',
      transcript,
      ''
    ].join('\n');
  }

  function exportConversation() {
    const title = getTitle();
    const filename = `${new Date().toISOString().slice(0, 16).replace(/[:T]/g, '-').replace(/-$/, '')}_chatgpt_${slugify(title)}.md`;
    const markdown = buildMarkdown();
    const blob = new Blob([markdown], { type: 'text/markdown;charset=utf-8' });
    const url = URL.createObjectURL(blob);

    if (typeof GM_download === 'function') {
      GM_download({ url, name: filename, saveAs: true });
    } else {
      const link = document.createElement('a');
      link.href = url;
      link.download = filename;
      link.click();
    }
  }

  function ensureButton() {
    if (document.getElementById(BUTTON_ID)) {
      return;
    }

    const button = document.createElement('button');
    button.id = BUTTON_ID;
    button.type = 'button';
    button.textContent = 'Export Obsidian';
    button.style.position = 'fixed';
    button.style.right = '20px';
    button.style.bottom = '20px';
    button.style.zIndex = '99999';
    button.style.padding = '10px 14px';
    button.style.borderRadius = '999px';
    button.style.border = '1px solid rgba(255,255,255,0.2)';
    button.style.background = '#111827';
    button.style.color = '#f9fafb';
    button.style.cursor = 'pointer';
    button.style.fontSize = '14px';
    button.style.boxShadow = '0 10px 25px rgba(0,0,0,0.25)';
    button.addEventListener('click', exportConversation);
    document.body.appendChild(button);
  }

  const observer = new MutationObserver(() => ensureButton());
  observer.observe(document.documentElement, { childList: true, subtree: true });
  ensureButton();
})();
