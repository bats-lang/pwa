// android-smoke: what the smoke script's page-state expression answers in the page or worker
// that stdin describes (pwa#425): {source, target: {document, controller, entries}}. The entries
// are its resource timing and marks; a target with no document is a worker.
const vm = require('vm');
const { source, target } = JSON.parse(require('fs').readFileSync(0, 'utf8'));
const context = vm.createContext({
  location: { href: target.url },
  performance: {
    timeOrigin: Date.parse(target.opened),
    now: () => 120000,
    getEntriesByType: (type) => target.entries.filter((entry) => entry.entryType === type),
  },
  navigator: target.document
    ? { serviceWorker: { controller: { state: 'activated' } } }
    : {},
  ...(target.document ? { document: target.document } : {}),
});
context.self = context;
process.stdout.write(vm.runInContext(source, context));
