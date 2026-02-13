// Mandelbrot: simple iteration count (checksum version)
long main() {
    long width = 16;
    long height = 12;
    long max_iter = 16;
    long checksum = 0;
    
    long y = 0;
    while (y != height) {
        long x = 0;
        while (x != width) {
            long cx = (x - 11) * 64;
            long cy = (y - 6) * 85;
            
            long zx = 0;
            long zy = 0;
            long iter = 0;
            long done = 0;
            
            while (iter != max_iter) {
                if (done == 0) {
                    long zx2 = (zx * zx) >> 12;
                    long zy2 = (zy * zy) >> 12;
                    long cond = zx2 + zy2 > 16384;
                    
                    if (cond == 0) {
                        long new_zx = zx2 - zy2 + cx;
                        long new_zy = ((zx * zy) >> 11) + cy;
                        zx = new_zx;
                        zy = new_zy;
                    }
                    done = cond;
                }
                iter = iter + 1;
            }
            
            checksum = checksum + iter - done;
            x = x + 1;
        }
        y = y + 1;
    }
    
    return checksum;
}
