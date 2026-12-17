class G5Slider extends HTMLComponent {
    cpName = 'slider';
    constructor() {
        super();
    }

    static get observedAttributes() {
        return ['icon', 'icon-alt', 'label', 'orient', 'min', 'max', 'value'];
    }

    /** @returns {string} */
    get icon() { return this.getAttribute('icon'); }
    /** @param {string} val */
    set icon(val) { this.setAttribute('icon', val); }

    /** @returns {string} */
    get iconAlt() { return this.getAttribute('icon-alt'); }
    /** @param {string} val */
    set iconAlt(val) { this.setAttribute('icon-alt', val); }

    /** @returns {string} */
    get label() { return this.getAttribute('label'); }
    /** @param {string} val */
    set label(val) { this.setAttribute('label', val); }

    /** @returns {string} */
    get orient() { return this.getAttribute('orient'); }
    /** @param {string} val */
    set orient(val) { this.setAttribute('orient', val); }

    /** @returns {string} */
    get min() { return this.getAttribute('min'); }
    /** @param {string} val */
    set min(val) { this.setAttribute('min', val); }

    /** @returns {string} */
    get max() { return this.getAttribute('max'); }
    /** @param {string} val */
    set max(val) { this.setAttribute('max', val); }

    /** @returns {string} */
    get value() {
        return this._inputEl ? this._inputEl.value : this.getAttribute('value');
    }
    /** @param {string} val */
    set value(val) { this.setAttribute('value', val); }

    onReady() {
        this._labelEl = this.querySelector('.g5-slider-label');
        this._inputEl = this.querySelector('.g5-slider-input');
        this._iconEl = this.querySelector('.g5-slider-icon');

        if (this._inputEl) {
            const inputId = this.getUniqueId('input');
            this._inputEl.id = inputId;
            this._inputEl.addEventListener('change', () => this.onValueChange());

            if (this._labelEl) {
                this._labelEl.id = this.getUniqueId('label');
                this._labelEl.setAttribute('for', inputId);
            }
        }

        if (this._iconEl) {
            this._iconEl.id = this.getUniqueId('icon');
        }
    }

    /**
     * Called when an attribute has changed
     * @param {string} [name] the attribute name
     * @param {string} [oldVal] the old attribute value
     * @param {string} [newVal] the new attribute value
     */
    attributeChangedCallback(name, oldVal, newVal) {
        if (!this._templateLoaded || !this._inputEl) {
            return;
        }

        const syncAll = !name;

        if (syncAll || name === 'icon' || name === 'icon-alt') {
            this._syncIcon();
        }
        if (syncAll || name === 'label') {
            this._syncLabel();
        }
        if (syncAll || name === 'orient') {
            this._syncOrientation();
        }
        if (syncAll || name === 'min') {
            if (this.hasAttribute('min')) {
                this._inputEl.setAttribute('min', this.getAttribute('min'));
            }
        }
        if (syncAll || name === 'max') {
            if (this.hasAttribute('max')) {
                this._inputEl.setAttribute('max', this.getAttribute('max'));
            }
        }
        if (syncAll || name === 'value') {
            if (this.hasAttribute('value')) {
                const val = this.getAttribute('value');
                this._inputEl.setAttribute('value', val);
                this._inputEl.value = val;
            }
        }
    }

    _syncLabel() {
        const labelText = this.getAttribute('label');
        if (labelText !== null && labelText.trim() !== '') {
            if (this._labelEl) {
                this._labelEl.textContent = labelText.trim();
                this._labelEl.hidden = false;
            }
            this._inputEl.removeAttribute('aria-label');
        } else {
            if (this._labelEl) {
                this._labelEl.textContent = '';
                this._labelEl.hidden = true;
            }
            const fallback = this.getAttribute('aria-label') || this.id || 'Slider';
            this._inputEl.setAttribute('aria-label', fallback);
        }
    }

    _syncOrientation() {
        const orient = this.getAttribute('orient');
        if (orient) {
            this._inputEl.setAttribute('orient', orient);
            const normalized = orient.toLowerCase();
            if (normalized === 'vertical' || normalized === 'horizontal') {
                this._inputEl.setAttribute('aria-orientation', normalized);
            } else {
                this._inputEl.removeAttribute('aria-orientation');
            }
        } else {
            this._inputEl.removeAttribute('orient');
            this._inputEl.removeAttribute('aria-orientation');
        }
    }

    _syncIcon() {
        if (!this._iconEl) {
            return;
        }
        const iconAlt = this.getAttribute('icon-alt');
        this._iconEl.setAttribute('alt', iconAlt !== null ? iconAlt : '');

        if (this.icon) {
            this._iconEl.setAttribute('src', this.icon);
            this._iconEl.style.display = '';
        } else {
            this._iconEl.removeAttribute('src');
            this._iconEl.style.display = 'none';
        }
    }

    onValueChange() {
        if (!this._inputEl) {
            return;
        }
        if (this.callback != undefined) {
            this.callback(this._inputEl.value);
        } else {
            console.log(this._inputEl.value);
        }
    }
}

window.customElements.define('g5-slider', G5Slider);