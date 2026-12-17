// Example JavaScript file for Pegasus CLI
// This demonstrates various JavaScript constructs

const greeting = "Hello, World!";
let counter = 0;

function sayHello(name) {
    console.log(`Hello, ${name}!`);
    counter++;
}

class Person {
    constructor(firstName, lastName) {
        this.firstName = firstName;
        this.lastName = lastName;
    }

    getFullName() {
        return `${this.firstName} ${this.lastName}`;
    }
}

// Arrow functions
const add = (a, b) => a + b;
const multiply = (x, y) => {
    return x * y;
};

// Array methods
const numbers = [1, 2, 3, 4, 5];
const doubled = numbers.map(n => n * 2);
const sum = numbers.reduce((acc, n) => acc + n, 0);

// Object destructuring
const person = { name: "Alice", age: 30 };
const { name, age } = person;

// Async/await
async function fetchData() {
    try {
        const response = await fetch("/api/data");
        const data = await response.json();
        return data;
    } catch (error) {
        console.error("Error:", error);
    }
}

// Export
module.exports = { sayHello, Person, add };
