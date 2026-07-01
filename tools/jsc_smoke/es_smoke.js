function assert(condition, message) {
    if (!condition) {
        throw new Error(message || "assertion failed");
    }
}

const data = [1, 2, 3, 4].map((value) => value * 2);
assert(data.join(",") === "2,4,6,8", "Array.map or arrow functions failed");

const object = { name: "BB10Browser", gate: "JSC" };
const clone = { ...object, ok: true };
assert(clone.name === "BB10Browser" && clone.ok === true, "object spread failed");

class Counter {
    #value = 0;

    next() {
        this.#value += 1;
        return this.#value;
    }
}

const counter = new Counter();
assert(counter.next() === 1 && counter.next() === 2, "class private fields failed");

const total = [10, 20, 30].reduce((sum, value) => sum + value, 0);
assert(total === 60, "Array.reduce failed");

print("JSC smoke OK: ES syntax and runtime basics passed");
