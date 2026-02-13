// Fibonacci: compute fib(10) = 55
long main() {
    long n = 10;
    long a = 0;
    long b = 1;
    while (n != 0) {
        long temp = a + b;
        a = b;
        b = temp;
        n = n - 1;
    }
    return a;
}
