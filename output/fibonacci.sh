#!/bin/bash

# Function to generate Fibonacci sequence
fibonacci() {
    local a=0 b=1
    for (( i=0; i<=$1; i++ )); do
        echo -n "$a ";
        local temp=$a
        a=$b
        b=$((temp + b))
    done
    echo
}

# Function to find the nth Fibonacci number
fibonacci_nth() {
    local n=$1
    local a=0 b=1
    for (( i=0; i<n; i++ )); do
        local temp=$a
        a=$b
        b=$((temp + b))
    done
    echo $a
}

# Function to check if a number is a Fibonacci number
is_fibonacci() {
    local num=$1
    local a=0 b=1
    while [ $b -lt "$num" ]; do
        local temp=$b
        b=$((temp + a))
        a=$temp
    done
    if [ $b -eq "$num" ]; then
        echo "true"
    else
        echo "false"
    fi
}

# Main script
echo "Fibonacci sequence up to 10:"
fibonacci 10

echo "Fibonacci number at position 10:"
fibonacci_nth 10

echo "Is 13 a Fibonacci number?"
is_fibonacci 13

echo "Is 22 a Fibonacci number?"
is_fibonacci 22
