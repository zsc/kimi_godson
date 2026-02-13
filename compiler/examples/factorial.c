// Factorial: compute 10!
long main() {
    long n = 10;
    long result = 1;
    while (n != 0) {
        result = result * n;
        n = n - 1;
    }
    return result;
}
