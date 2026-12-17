class G5Button extends HTMLComponent {
    cpName = 'button';

    constructor() {
        super();
    }

    static get observedAttributes() {
        return ['label', 'disabled'];
    }

    /** @returns {string} */
    get label() { return this.getAttribute('label'); }
    /** @param {string} val */
    set label(val) { this.setAttribute('label', val); }

    onReady() {
        this._buttonEl = this.querySelector('.g5-button-control');
        if (this._buttonEl) {
            this._buttonEl.id = this.getUniqueId('button');
            this._buttonEl.addEventListener('click', (event) => this.onClick(event));
        }
    }

    /**
     * Called when an attribute has changed
     * @param {string} [name] the attribute name
     * @param {string} [oldVal] the old attribute value
     * @param {string} [newVal] the new attribute value
     */
    attributeChangedCallback(name, oldVal, newVal) {
        if (!this._templateLoaded || !this._buttonEl) {
            return;
        }

        const syncAll = !name;

        if (syncAll || name === 'label') {
            const labelText = this.getAttribute('label');
            if (labelText !== null && labelText.trim() !== '') {
                this._buttonEl.textContent = labelText.trim();
                this._buttonEl.removeAttribute('aria-label');
            } else {
                this._buttonEl.textContent = '';
                const fallback = this.getAttribute('aria-label') || this.id || 'Button';
                this._buttonEl.setAttribute('aria-label', fallback);
            }
        }

        if (syncAll || name === 'disabled') {
            if (this.hasAttribute('disabled')) {
                this._buttonEl.setAttribute('disabled', '');
            } else {
                this._buttonEl.removeAttribute('disabled');
            }
        }
    }

    onClick(event) {
        if (typeof this.callback === 'function') {
            this.callback(event);
        }
    }
}

window.customElements.define('g5-button', G5Button);