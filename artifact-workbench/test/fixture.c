int workbench_product(int price, int quantity) {
    return price * quantity;
}

int main(void) {
    return workbench_product(7, 3) == 21 ? 0 : 1;
}
