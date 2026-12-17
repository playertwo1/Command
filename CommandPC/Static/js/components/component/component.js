class HTMLComponent extends HTMLElement {
    static _instanceCounter = 0;
    cpName = '';

    constructor() {
        super();
        this._instanceId = ++HTMLComponent._instanceCounter;
        this._templateLoaded = false;

        const init = () => this._loadComponent();
        if (typeof window.$ === 'function') {
            $(document).ready(init);
        } else if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', init, { once: true });
        } else {
            Promise.resolve().then(init);
        }
    }

    /**
     * Generates a unique ID scoped to this component instance.
     * @param {string} [part] Optional suffix describing the internal element.
     * @returns {string}
     */
    getUniqueId(part) {
        if (!this._idPrefix) {
            const base = this.id || this.cpName || 'component';
            this._idPrefix = `${base}-${this._instanceId}`;
        }
        return part ? `${this._idPrefix}-${part}` : this._idPrefix;
    }

    async _loadComponent() {
        if (!this.cpName || this._templateLoaded) {
            return;
        }
        const basePath = `js/components/${this.cpName}/${this.cpName}`;
        const response = await fetch(`${basePath}.html`);
        if (!response.ok) {
            return;
        }
        const html = await response.text();
        this.insertAdjacentHTML('beforeend', html);

        const head = document.getElementsByTagName('head')[0];
        if (head) {
            const resource = document.createElement('link');
            resource.rel = 'stylesheet';
            resource.type = 'text/css';
            resource.href = `${basePath}.css`;
            if (!this.isResourceLoaded(resource)) {
                head.appendChild(resource);
            }
        }

        this._templateLoaded = true;
        this.onReady();
        this.attributeChangedCallback();
    }

    /** @param {Function} callback */
    setCallback(callback) {
        this.callback = callback;
    }
    onReady() {}
    attributeChangedCallback() {}

    isResourceLoaded(resource) {
        const scripts = document.getElementsByTagName('script');
        const links = document.getElementsByTagName('link');
        let elements = undefined;
        if (resource.type == 'text/css') elements = links;
        else if (resource.type == 'text/javascript') elements = scripts;
        let result = false;
        if (elements != undefined) {
            for (const el of elements) {
                if (resource.type == 'text/css') {
                    result = el.href == resource.href;
                } else if (resource.type == 'text/javascript') {
                    result = el.src == resource.src;
                }
                if (result) break;
            }
        }
        return result;
    }
}