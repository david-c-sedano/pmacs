// ES Module example
// Demonstrates import/export syntax

import { readFile } from 'fs/promises';
import path from 'path';

export const VERSION = "1.0.0";

export function processData(input) {
    return input.map(item => ({
        ...item,
        processed: true,
        timestamp: Date.now()
    }));
}

export class DataProcessor {
    #privateField;

    constructor() {
        this.#privateField = 0;
    }

    async loadFile(filePath) {
        const content = await readFile(filePath, 'utf8');
        return JSON.parse(content);
    }

    static create() {
        return new DataProcessor();
    }
}

// Default export
export default DataProcessor;
