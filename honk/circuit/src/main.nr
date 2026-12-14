// Knowledge of two field elements with a public sum and a public product.
fn main(x: Field, y: Field, sum: pub Field, product: pub Field) {
    assert(x + y == sum);
    assert(x * y == product);
}
