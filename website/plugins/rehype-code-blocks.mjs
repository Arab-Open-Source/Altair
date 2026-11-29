const languageLabels = {
  sh: 'Shell',
  shell: 'Shell',
  bash: 'Shell',
  crystal: 'Crystal',
  cr: 'Crystal',
  ruby: 'Ruby',
  yaml: 'YAML',
  yml: 'YAML',
  json: 'JSON',
  html: 'HTML',
  erb: 'ERB',
  powershell: 'PowerShell',
  cmd: 'Cmd',
  text: 'Text',
  diff: 'Diff',
};

function textOf(node) {
  if (node.type === 'text') return node.value;
  return (node.children ?? []).map(textOf).join('');
}

function hasLink(node) {
  if (node.tagName === 'a') return true;
  return (node.children ?? []).some(hasLink);
}

function classesOf(node) {
  const value = node?.properties?.className ?? [];
  return Array.isArray(value) ? value.map(String) : [String(value)];
}

function languageOf(pre) {
  const code = pre.children?.find((child) => child.tagName === 'code');
  const dataLanguage = pre.properties?.['data-language'] ?? pre.properties?.dataLanguage;
  if (dataLanguage) return String(dataLanguage).toLowerCase();
  const classes = [...classesOf(pre), ...classesOf(code)];
  const language = classes.find((value) => value.startsWith('language-'));
  return (language?.slice('language-'.length) ?? 'text').toLowerCase();
}

export default function rehypeCodeBlocks() {
  return (tree) => {
    function walk(parent) {
      if (!Array.isArray(parent.children)) return;
      parent.children = parent.children.map((node) => {
        if (node.type !== 'element') return node;

        if (node.tagName === 'pre') {
          const language = languageOf(node);
          const header = {
            type: 'element',
            tagName: 'div',
            properties: { className: ['code-block-head'] },
            children: [
              {
                type: 'element',
                tagName: 'span',
                properties: { className: ['code-language'] },
                children: [{ type: 'text', value: languageLabels[language] ?? language }],
              },
              {
                type: 'element',
                tagName: 'button',
                properties: {
                  type: 'button',
                  className: ['code-copy'],
                  'data-code-copy': '',
                  'aria-label': 'Copy code to clipboard',
                },
                children: [
                  {
                    type: 'element',
                    tagName: 'span',
                    properties: {},
                    children: [{ type: 'text', value: 'Copy' }],
                  },
                ],
              },
            ],
          };

          return {
            type: 'element',
            tagName: 'div',
            properties: { className: ['code-block'], tabIndex: 0 },
            children: [header, node],
          };
        }

        if ((node.tagName === 'h2' || node.tagName === 'h3') && node.properties?.id && !hasLink(node)) {
          const text = textOf(node).trim();
          node.children.push({
            type: 'element',
            tagName: 'a',
            properties: {
              className: ['heading-anchor'],
              href: `#${node.properties.id}`,
              'aria-label': `Link to ${text || 'section'}`,
            },
            children: [{ type: 'text', value: '#' }],
          });
        }

        walk(node);
        return node;
      });
    }

    walk(tree);
  };
}
